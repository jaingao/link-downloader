# ---------------------------------------------------------------- iOS 端桥接（附加）

class _IOSCallback:
    """iOS 端进度回调：进度写到一个 JSON 文件，Swift 端定时轮询；取消靠一个取消标记文件。

    download() 会把本对象再包一层 _SafeCallback，它只调用 on_progress / is_cancelled / on_retry 三个方法。
    """

    def __init__(self, progress_file, cancel_file):
        self._pf = progress_file
        self._cf = cancel_file
        self._write({'done': 0, 'total': 0, 'speed': 0, 'stage': ''})

    def _write(self, d):
        try:
            tmp = self._pf + '.tmp'
            with open(tmp, 'w', encoding='utf-8') as f:
                json.dump(d, f, ensure_ascii=False)
            os.replace(tmp, self._pf)
        except Exception:  # noqa: BLE001 - 进度文件写失败不影响下载
            pass

    def on_progress(self, done, total, speed, stage=''):
        try:
            self._write({'done': int(done or 0), 'total': int(total or 0),
                         'speed': int(speed or 0), 'stage': str(stage or '')})
        except Exception:  # noqa: BLE001
            pass

    def on_retry(self, text):
        try:
            self._write({'stage': str(text or '')})
        except Exception:  # noqa: BLE001
            pass

    def is_cancelled(self):
        return os.path.exists(self._cf)


def dispatch(payload):
    """Swift 端的统一入口：传入 JSON 字符串，返回 JSON 字符串。

    支持的操作：
      init      {files_dir, cache_dir}
      preload   {}
      extract_urls {text}
      parse     {url}
      download  {key, index, out_dir, progress_file, cancel_file}
    """
    try:
        req = json.loads(payload)
    except Exception:  # noqa: BLE001
        return json.dumps({'ok': False, 'error': '无效的请求数据'}, ensure_ascii=False)
    op = req.get('op')
    try:
        if op == 'init':
            cache_dir = req.get('cache_dir') or ''
            init(req.get('files_dir') or '', cache_dir)
            if cache_dir:
                os.chdir(cache_dir)          # 把工作目录切到可写目录，避免往只读 bundle 写东西
            return json.dumps({'ok': True}, ensure_ascii=False)
        if op == 'preload':
            seconds = preload()
            return json.dumps({'ok': True, 'seconds': seconds}, ensure_ascii=False)
        if op == 'apply_settings':
            set_codec_pref(req.get('codec_pref') or 'compat')
            set_connections(req.get('connections') or 8)
            set_show_hdr(bool(req.get('show_hdr', True)))
            return json.dumps({'ok': True}, ensure_ascii=False)
        if op == 'extract_urls':
            urls = json.loads(extract_urls(req.get('text') or ''))   # extract_urls 返回的是 JSON 字符串
            return json.dumps({'ok': True, 'urls': urls}, ensure_ascii=False)
        if op == 'parse':
            r = parse(req.get('url') or '')
            return json.dumps({'ok': True, 'result': json.loads(r)}, ensure_ascii=False)
        if op == 'download':
            cb = _IOSCallback(req.get('progress_file') or '', req.get('cancel_file') or '')
            r = download(req.get('key') or '', int(req.get('index') or 0),
                         req.get('out_dir') or '', cb, want_subs=False)   # iOS 暂不处理字幕，跳过下载
            return json.dumps({'ok': True, 'result': json.loads(r)}, ensure_ascii=False)
        return json.dumps({'ok': False, 'error': f'未知操作：{op}'}, ensure_ascii=False)
    except Exception:  # noqa: BLE001 - 任何异常都以 JSON 返回，不让 Swift 端拿到异常对象
        import traceback
        return json.dumps({'ok': False, 'error': traceback.format_exc()}, ensure_ascii=False)
