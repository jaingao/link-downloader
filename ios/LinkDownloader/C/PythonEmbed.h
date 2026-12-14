#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 嵌入 CPython 运行时的最小封装：初始化解释器，并把一段 JSON 交给 ios_bridge.dispatch 执行。
@interface PythonEmbed : NSObject

/// 初始化 Python 解释器（只能调用一次）。
/// @param home PYTHONHOME 前缀（其下应有 lib/python3.13 标准库）。
/// @param path PYTHONPATH 追加路径（本 App 的 Python 代码目录）。
/// @param error 失败时返回错误信息。
+ (BOOL)initializeWithHome:(NSString *)home
                   path:(NSString *)path
                  error:(NSError **)error;

/// 调用 ios_bridge.dispatch(payload)，返回 JSON 字符串。
/// 内部用 GIL 保护，可安全地从任意线程调用。
+ (NSString *)dispatch:(NSString *)json;

@end

NS_ASSUME_NONNULL_END
