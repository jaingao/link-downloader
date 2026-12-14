#import "PythonEmbed.h"
#import <Python/Python.h>

static BOOL s_initialized = NO;

@implementation PythonEmbed

+ (BOOL)initializeWithHome:(NSString *)home path:(NSString *)path error:(NSError **)error {
    if (s_initialized) {
        return YES;
    }

    PyStatus status;
    PyPreConfig preconfig;
    PyConfig config;
    wchar_t *wtmp = NULL;

    // 预初始化：强制 UTF-8 模式（文件系统编码、locale 统一为 UTF-8）。
    PyPreConfig_InitIsolatedConfig(&preconfig);
    preconfig.utf8_mode = 1;
    status = Py_PreInitialize(&preconfig);
    if (PyStatus_Exception(status)) {
        goto fail_preinit;
    }

    // 主配置：用 python 配置（启用 site 导入，让 site-packages 自动进 sys.path）。
    PyConfig_InitPythonConfig(&config);
    config.parse_argv = 0;              // 不解析进程参数
    config.write_bytecode = 0;          // 签名后的 bundle 只读，不能写 .pyc
    config.buffered_stdio = 0;          // 输出不缓冲，日志即时可见
    config.install_signal_handlers = 1;

    // PYTHONHOME 前缀：其下是 lib/python3.13 标准库
    if (home) {
        wtmp = Py_DecodeLocale([home UTF8String], NULL);
        status = PyConfig_SetString(&config, &config.home, wtmp);
        PyMem_RawFree(wtmp);
        wtmp = NULL;
        if (PyStatus_Exception(status)) {
            goto fail_config;
        }
    }

    // PYTHONPATH：让 import app / import ios_bridge 命中 App 的 Python 代码目录
    if (path) {
        wtmp = Py_DecodeLocale([path UTF8String], NULL);
        status = PyConfig_SetString(&config, &config.pythonpath_env, wtmp);
        PyMem_RawFree(wtmp);
        wtmp = NULL;
        if (PyStatus_Exception(status)) {
            goto fail_config;
        }
    }

    status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);
    if (PyStatus_Exception(status)) {
        goto fail_init;
    }

    // 初始化后当前线程持有 GIL；释放它，让 dispatch 用 PyGILState 从任意线程安全进入。
    PyEval_SaveThread();

    s_initialized = YES;
    return YES;

fail_config:
    PyConfig_Clear(&config);
    goto fail_init;

fail_preinit:
    if (error) {
        NSString *msg = [NSString stringWithUTF8String:status.err_msg ? status.err_msg : "Python pre-init failed"];
        *error = [NSError errorWithDomain:@"PythonEmbed" code:1
                                 userInfo:@{NSLocalizedDescriptionKey: msg ?: @"Python 初始化失败"}];
    }
    return NO;

fail_init:
    if (error) {
        NSString *msg = [NSString stringWithUTF8String:status.err_msg ? status.err_msg : "Python init failed"];
        *error = [NSError errorWithDomain:@"PythonEmbed" code:1
                                 userInfo:@{NSLocalizedDescriptionKey: msg ?: @"Python 初始化失败"}];
    }
    return NO;
}

static NSString *jsonQuoted(NSString *s) {
    // 极简转义：把反斜杠、双引号、换行处理成合法 JSON 字符串。
    NSMutableString *out = [NSMutableString stringWithString:s];
    [out replaceOccurrencesOfString:@"\\" withString:@"\\\\" options:0 range:NSMakeRange(0, out.length)];
    [out replaceOccurrencesOfString:@"\"" withString:@"\\\"" options:0 range:NSMakeRange(0, out.length)];
    [out replaceOccurrencesOfString:@"\n" withString:@"\\n" options:0 range:NSMakeRange(0, out.length)];
    [out replaceOccurrencesOfString:@"\r" withString:@"\\r" options:0 range:NSMakeRange(0, out.length)];
    [out replaceOccurrencesOfString:@"\t" withString:@"\\t" options:0 range:NSMakeRange(0, out.length)];
    return out;
}

+ (NSString *)currentPythonError {
    NSString *fallback = @"{\"ok\":false,\"error\":\"Python 错误\"}";
    if (!PyErr_Occurred()) {
        return fallback;
    }
    PyObject *ptype = NULL, *pvalue = NULL, *ptraceback = NULL;
    PyErr_Fetch(&ptype, &pvalue, &ptraceback);
    PyErr_NormalizeException(&ptype, &pvalue, &ptraceback);
    if (pvalue != NULL) {
        PyObject *str = PyObject_Str(pvalue);
        if (str != NULL) {
            const char *c = PyUnicode_AsUTF8(str);
            if (c != NULL) {
                NSString *msg = [NSString stringWithUTF8String:c];
                fallback = [NSString stringWithFormat:@"{\"ok\":false,\"error\":\"%@\"}", jsonQuoted(msg)];
            }
            Py_DECREF(str);
        }
    }
    Py_XDECREF(ptype);
    Py_XDECREF(pvalue);
    Py_XDECREF(ptraceback);
    return fallback;
}

+ (NSString *)dispatch:(NSString *)json {
    if (!s_initialized) {
        return @"{\"ok\":false,\"error\":\"Python 未初始化\"}";
    }
    if (json == nil) {
        json = @"{}";
    }

    PyGILState_STATE gstate = PyGILState_Ensure();
    NSString *result = @"{\"ok\":false,\"error\":\"Python 错误\"}";

    PyObject *mod = PyImport_ImportModule("ios_bridge");
    if (mod == NULL) {
        result = [self currentPythonError];
        goto done;
    }

    PyObject *fn = PyObject_GetAttrString(mod, "dispatch");
    Py_DECREF(mod);
    if (fn == NULL || !PyCallable_Check(fn)) {
        Py_XDECREF(fn);
        result = @"{\"ok\":false,\"error\":\"找不到 dispatch 函数\"}";
        goto done;
    }

    PyObject *arg = PyUnicode_FromString([json UTF8String]);
    PyObject *res = arg ? PyObject_CallFunctionObjArgs(fn, arg, NULL) : NULL;
    Py_XDECREF(arg);
    Py_DECREF(fn);

    if (res == NULL) {
        result = [self currentPythonError];
        goto done;
    }

    const char *c = PyUnicode_AsUTF8(res);
    result = c ? [NSString stringWithUTF8String:c] : @"{}";
    Py_DECREF(res);

done:
    PyGILState_Release(gstate);
    return result;
}

@end
