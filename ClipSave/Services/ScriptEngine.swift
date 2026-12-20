import Foundation
import JavaScriptCore
import AppKit
import CryptoKit

final class ScriptEngine {
    static let shared = ScriptEngine()

    /// Called for window.dispatchEvent(CustomEvent('script-stream-...'))
    var streamHandler: ((String, [String: Any]) -> Void)?

    private var runners: [UUID: ScriptRunner] = [:]

    func execute(script: UserScript, item: ClipboardItem, completion: @escaping (ScriptResult) -> Void) {
        let runnerID = UUID()
        let runner = ScriptRunner(id: runnerID, script: script, item: item) { [weak self] result in
            completion(result)
            self?.runners.removeValue(forKey: runnerID)
        }
        runners[runnerID] = runner
        runner.start()
    }
}

final class ScriptRunner: NSObject {
    let runnerID: UUID
    let script: UserScript
    let item: ClipboardItem
    private let completion: (ScriptResult) -> Void
    private var context: JSContext?
    private var finished = false
    private var timeoutWork: DispatchWorkItem?
    private var fetchDelegates: [String: FetchDelegate] = [:]
    private var httpTasks: [URLSessionDataTask] = []
    private var timers: [Int: DispatchWorkItem] = [:]

    init(id: UUID, script: UserScript, item: ClipboardItem, completion: @escaping (ScriptResult) -> Void) {
        self.runnerID = id
        self.script = script
        self.item = item
        self.completion = completion
    }

    func start() {
        guard let ctx = JSContext() else {
            finish(ScriptResult(error: "无法创建脚本执行环境", scriptName: script.name, status: .error))
            return
        }
        context = ctx
        installHostFunctions(ctx)

        let preludeResult = ctx.evaluateScript(Self.prelude)
        if let exception = ctx.exception {
            finish(ScriptResult(error: exception.toString() ?? "脚本环境初始化失败", scriptName: script.name, status: .error))
            return
        }
        _ = preludeResult

        // Provide item object
        let dict = item.scriptDictionary(includeImageData: !(item.imageData?.isEmpty ?? true))
        if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.withoutEscapingSlashes]),
           let json = String(data: data, encoding: .utf8) {
            ctx.evaluateScript("globalThis.item = \(json);")
        }

        guard ctx.exception == nil else {
            finish(ScriptResult(error: ctx.exception?.toString() ?? "脚本参数错误", scriptName: script.name, status: .error))
            return
        }

        let cleanCode = Self.removeImports(from: script.script)
        let wrapped = "__csAttach((async function(){\n\(cleanCode)\n})());"
        ctx.exception = nil
        _ = ctx.evaluateScript(wrapped)
        if let exception = ctx.exception {
            finish(ScriptResult(error: exception.toString() ?? "脚本语法错误", scriptName: script.name, status: .error))
            return
        }

        guard !finished else { return }

        let work = DispatchWorkItem { [weak self] in
            self?.finish(ScriptResult(error: "脚本执行超时（超过12秒）", scriptName: self?.script.name, status: .error))
        }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
    }

    private static func removeImports(from code: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"import\s*\{[^}]+\}\s*from\s*['"]@clipsave/api['"];?\s*\n?"#) else { return code }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.stringByReplacingMatches(in: code, options: [], range: range, withTemplate: "")
    }

    private func installHostFunctions(_ ctx: JSContext) {
        let resolveBlock: @convention(block) (String) -> Void = { [weak self] payload in
            self?.handleResolve(payload)
        }
        let rejectBlock: @convention(block) (String) -> Void = { [weak self] message in
            self?.finish(ScriptResult(error: message, scriptName: self?.script.name, status: .error))
        }
        let logBlock: @convention(block) (String, String) -> Void = { level, message in
            NSLog("ClipSave script [%@]: %@", level, message)
        }
        let encodeBlock: @convention(block) (String) -> String = { text in
            Data(text.utf8).base64EncodedString()
        }
        let decodeBlock: @convention(block) (String) -> String = { b64 in
            guard let data = Data(base64Encoded: b64) else { return "" }
            return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        }
        let btoaBlock: @convention(block) (String) -> String = { binary in
            var bytes: [UInt8] = []
            bytes.reserveCapacity(binary.unicodeScalars.count)
            for scalar in binary.unicodeScalars { bytes.append(UInt8(scalar.value & 0xFF)) }
            return Data(bytes).base64EncodedString()
        }
        let atobBlock: @convention(block) (String) -> String = { b64 in
            guard let data = Data(base64Encoded: b64) else { return "" }
            return String(data: data, encoding: .isoLatin1) ?? ""
        }
        let hmacBlock: @convention(block) (String, String) -> String = { keyB64, dataB64 in
            guard let keyData = Data(base64Encoded: keyB64), let messageData = Data(base64Encoded: dataB64) else { return "" }
            let key = SymmetricKey(data: keyData)
            let mac = HMAC<SHA256>.authenticationCode(for: messageData, using: key)
            return Data(mac).base64EncodedString()
        }
        let shaBlock: @convention(block) (String) -> String = { dataB64 in
            guard let data = Data(base64Encoded: dataB64) else { return "" }
            return Data(SHA256.hash(data: data)).base64EncodedString()
        }
        let streamBlock: @convention(block) (String, String) -> Void = { [weak self] type, detailJSON in
            guard let self else { return }
            var detail: [String: Any] = [:]
            if let data = detailJSON.data(using: .utf8),
               let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                detail = parsed
            }
            detail["__runner"] = self.script.name
            ScriptEngine.shared.streamHandler?(type, detail)
        }
        let alertBlock: @convention(block) (String, String) -> Void = { [weak self] alertID, message in
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = "提示"
                alert.informativeText = message
                alert.addButton(withTitle: "确定")
                if let window = NSApp.mainWindow ?? NSApp.keyWindow {
                    alert.beginSheetModal(for: window) { _ in
                        self?.jsCall("__csAlertDone", [alertID])
                    }
                } else {
                    alert.runModal()
                    self?.jsCall("__csAlertDone", [alertID])
                }
            }
        }
        let fetchBlock: @convention(block) (String, String, String, String, String) -> Void = { [weak self] id, urlString, method, headersJSON, body in
            self?.startFetch(id: id, urlString: urlString, method: method, headersJSON: headersJSON, body: body)
        }
        let httpBlock: @convention(block) (String, String, String, String, String) -> Void = { [weak self] id, method, urlString, headersJSON, bodyJSON in
            self?.startHTTPRequest(id: id, method: method, urlString: urlString, headersJSON: headersJSON, bodyJSON: bodyJSON)
        }
        let timerSetBlock: @convention(block) (Int, Double) -> Void = { [weak self] timerID, delayMs in
            self?.setTimer(id: timerID, delayMs: delayMs)
        }
        let timerClearBlock: @convention(block) (Int) -> Void = { [weak self] timerID in
            self?.timers[timerID]?.cancel()
            self?.timers.removeValue(forKey: timerID)
        }
        let copyBlock: @convention(block) (String) -> Void = { text in
            DispatchQueue.main.async {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(text, forType: .string)
            }
        }

        let functions: [(String, Any)] = [
            ("__csResolve", resolveBlock),
            ("__csReject", rejectBlock),
            ("__csLog", logBlock),
            ("__csUtf8Encode", encodeBlock),
            ("__csUtf8Decode", decodeBlock),
            ("__csBtoa", btoaBlock),
            ("__csAtob", atobBlock),
            ("__csHmacSHA256", hmacBlock),
            ("__csSha256", shaBlock),
            ("__csStreamEvent", streamBlock),
            ("__csAlert", alertBlock),
            ("__csFetch", fetchBlock),
            ("__csHttp", httpBlock),
            ("__csSetTimer", timerSetBlock),
            ("__csClearTimer", timerClearBlock),
            ("__csCopyTextValue", copyBlock)
        ]
        for (name, block) in functions {
            ctx.setObject(block, forKeyedSubscript: name as NSString)
        }
    }

    private func jsCall(_ name: String, _ args: [Any]) {
        guard let context else { return }
        context.objectForKeyedSubscript(name)?.call(withArguments: args)
    }

    private func handleResolve(_ payload: String) {
        guard !finished else { return }
        let result = ScriptResult(error: nil, returnValue: nil, timestamp: Date(), scriptName: script.name, status: .completed)
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            finish(ScriptResult(error: nil, returnValue: payload, scriptName: script.name, status: .completed))
            return
        }
        let type = obj["t"] as? String ?? "undefined"
        if type == "undefined" {
            finish(ScriptResult(error: nil, returnValue: nil, scriptName: script.name, status: .completed))
            return
        }
        let value = obj["v"]
        if let dict = value as? [String: Any], let err = dict["error"] as? String, !err.isEmpty {
            finish(ScriptResult(error: err, returnValue: nil, scriptName: script.name, status: .error))
            return
        }
        var res = result
        res.returnValue = value
        finish(res)
    }

    private func finish(_ result: ScriptResult) {
        guard !finished else { return }
        finished = true
        timeoutWork?.cancel()
        timeoutWork = nil
        for (_, item) in timers { item.cancel() }
        timers.removeAll()
        for task in httpTasks { task.cancel() }
        httpTasks.removeAll()
        for (_, delegate) in fetchDelegates { delegate.cancel() }
        fetchDelegates.removeAll()
        completion(result)
    }

    // MARK: - Fetch

    private final class FetchDelegate: NSObject, URLSessionDataDelegate {
        weak var runner: ScriptRunner?
        let fetchID: String
        private var session: URLSession?
        private var task: URLSessionDataTask?
        private var responseSent = false

        init(runner: ScriptRunner, fetchID: String) {
            self.runner = runner
            self.fetchID = fetchID
        }

        func start(request: URLRequest) {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 300
            let s = URLSession(configuration: config, delegate: self, delegateQueue: .main)
            session = s
            let t = s.dataTask(with: request)
            task = t
            t.resume()
        }

        func cancel() {
            task?.cancel()
            session?.invalidateAndCancel()
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            completionHandler(.allow)
            guard !responseSent else { return }
            responseSent = true
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 200
            let statusText = http.map { HTTPURLResponse.localizedString(forStatusCode: $0.statusCode) } ?? ""
            var headers: [String: String] = [:]
            http?.allHeaderFields.forEach { key, value in
                headers[String(describing: key)] = String(describing: value)
            }
            let headersJSON = (try? JSONSerialization.data(withJSONObject: headers)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            runner?.jsCall("__csFetchResponse", [fetchID, status, statusText, headersJSON])
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            runner?.jsCall("__csFetchData", [fetchID, data.base64EncodedString()])
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error {
                runner?.jsCall("__csFetchEnd", [fetchID, error.localizedDescription])
            } else {
                runner?.jsCall("__csFetchEnd", [fetchID, ""])
            }
            runner?.fetchDelegates.removeValue(forKey: fetchID)
            session.invalidateAndCancel()
        }
    }

    private func startFetch(id: String, urlString: String, method: String, headersJSON: String, body: String) {
        guard let url = URL(string: urlString) else {
            jsCall("__csFetchEnd", [id, "Invalid URL: \(urlString)"])
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = method.uppercased()
        if let data = headersJSON.data(using: .utf8),
           let headers = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        }
        if !body.isEmpty {
            request.httpBody = Data(body.utf8)
        }
        let delegate = FetchDelegate(runner: self, fetchID: id)
        fetchDelegates[id] = delegate
        delegate.start(request: request)
    }

    // MARK: - csRequest

    private func startHTTPRequest(id: String, method: String, urlString: String, headersJSON: String, bodyJSON: String) {
        guard let url = URL(string: urlString) else {
            jsCall("__csHttpDone", [id, "", "创建请求失败: invalid URL"])
            return
        }
        let upperMethod = method.uppercased()
        var request = URLRequest(url: url)
        request.httpMethod = upperMethod
        request.timeoutInterval = 30
        if !headersJSON.isEmpty,
           let data = headersJSON.data(using: .utf8),
           let headers = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        } else if !headersJSON.isEmpty {
            jsCall("__csHttpDone", [id, "", "解析请求头失败"])
            return
        }
        if !bodyJSON.isEmpty && ["POST", "PUT", "PATCH"].contains(upperMethod) {
            request.httpBody = Data(bodyJSON.utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                if let error {
                    self?.jsCall("__csHttpDone", [id, "", "发送请求失败: \(error.localizedDescription)"])
                    return
                }
                let http = response as? HTTPURLResponse
                let status = http?.statusCode ?? 0
                let statusText = "\(status) \(http.map { HTTPURLResponse.localizedString(forStatusCode: $0.statusCode) } ?? "")"
                var headers: [String: String] = [:]
                http?.allHeaderFields.forEach { key, value in
                    headers[String(describing: key)] = String(describing: value)
                }
                let bodyData = data ?? Data()
                var parsedBody: Any = String(data: bodyData, encoding: .utf8) ?? ""
                if let json = try? JSONSerialization.jsonObject(with: bodyData, options: [.fragmentsAllowed]) {
                    parsedBody = json
                }
                let responseDict: [String: Any] = [
                    "status": status,
                    "statusText": statusText,
                    "headers": headers,
                    "body": parsedBody
                ]
                if let encoded = try? JSONSerialization.data(withJSONObject: responseDict, options: [.fragmentsAllowed]),
                   let jsonString = String(data: encoded, encoding: .utf8) {
                    self?.jsCall("__csHttpDone", [id, jsonString, ""])
                } else {
                    self?.jsCall("__csHttpDone", [id, "", "序列化响应失败"])
                }
            }
            self?.httpTasks.removeAll { $0.state == .completed }
        }
        httpTasks.append(task)
        task.resume()
    }

    // MARK: - Timers

    private func setTimer(id: Int, delayMs: Double) {
        let delay = max(0, delayMs / 1000.0)
        let work = DispatchWorkItem { [weak self] in
            self?.timers.removeValue(forKey: id)
            self?.jsCall("__csTimerFire", [id])
        }
        timers[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - JS prelude

    private static let prelude: String = #"""
    (function(){
      const __csLog = globalThis.__csLog || function(){};
      console = {
        log: function(){ __csLog('log', Array.prototype.map.call(arguments, String).join(' ')); },
        warn: function(){ __csLog('warn', Array.prototype.map.call(arguments, String).join(' ')); },
        error: function(){ __csLog('error', Array.prototype.map.call(arguments, String).join(' ')); },
        info: function(){ __csLog('info', Array.prototype.map.call(arguments, String).join(' ')); }
      };

      globalThis.window = globalThis;
      globalThis.CustomEvent = function(type, init) {
        this.type = type;
        this.detail = init && init.detail !== undefined ? init.detail : null;
      };
      globalThis.window.dispatchEvent = function(ev) {
        if (ev && ev.type) {
          try { __csStreamEvent(String(ev.type), JSON.stringify(ev.detail || {})); } catch(e) {}
        }
        return true;
      };

      function __bytesToB64(bytes) {
        let s = '';
        const chunk = 0x8000;
        for (let i = 0; i < bytes.length; i += chunk) {
          const sub = bytes.subarray ? bytes.subarray(i, i + chunk) : bytes.slice(i, i + chunk);
          s += String.fromCharCode.apply(null, sub);
        }
        return __csBtoa(s);
      }
      function __b64ToBytes(b64) {
        const s = __csAtob(b64 || '');
        const out = new Uint8Array(s.length);
        for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i) & 0xFF;
        return out;
      }
      globalThis.btoa = function(s) {
        s = String(s);
        for (let i = 0; i < s.length; i++) {
          if (s.charCodeAt(i) > 255) throw new Error('InvalidCharacterError: The string to be encoded contains characters outside of the Latin1 range.');
        }
        return __csBtoa(s);
      };
      globalThis.atob = function(s) {
        s = String(s).replace(/[\t\n\f\r ]/g, '');
        if (s.length % 4 === 1) throw new Error('InvalidCharacterError: The string to be decoded is not correctly encoded.');
        const m = s.match(/^([A-Za-z0-9+/]*)(={0,2})$/);
        if (!m) throw new Error('InvalidCharacterError: The string to be decoded is not correctly encoded.');
        if (m[2].length > 0 && s.length % 4 !== 0) throw new Error('InvalidCharacterError: The string to be decoded is not correctly encoded.');
        const padded = s + '='.repeat((4 - s.length % 4) % 4);
        return __csAtob(padded);
      };

      globalThis.TextEncoder = function() {
        this.encoding = 'utf-8';
        this.encode = function(str) { return __b64ToBytes(__csUtf8Encode(String(str))); };
      };
      globalThis.TextDecoder = function(encoding) {
        this.encoding = (encoding || 'utf-8').toLowerCase();
        this.__pending = new Uint8Array(0);
        this.decode = function(input, options) {
          if (input === undefined || input === null) {
            if (this.__pending.length > 0) {
              const out = __csUtf8Decode(__bytesToB64(this.__pending));
              this.__pending = new Uint8Array(0);
              return out;
            }
            return '';
          }
          let bytes;
          if (input instanceof Uint8Array) bytes = input;
          else if (input && input.buffer) bytes = new Uint8Array(input.buffer, input.byteOffset || 0, input.byteLength);
          else bytes = new Uint8Array(input);
          if (this.__pending.length > 0) {
            const merged = new Uint8Array(this.__pending.length + bytes.length);
            merged.set(this.__pending, 0);
            merged.set(bytes, this.__pending.length);
            bytes = merged;
            this.__pending = new Uint8Array(0);
          }
          if (options && options.stream && bytes.length > 0) {
            let i = bytes.length - 1;
            let cont = 0;
            while (i >= 0 && (bytes[i] & 0xC0) === 0x80 && cont < 3) { cont++; i--; }
            if (i >= 0) {
              const lead = bytes[i];
              let need = 1;
              if ((lead & 0xE0) === 0xC0) need = 2;
              else if ((lead & 0xF0) === 0xE0) need = 3;
              else if ((lead & 0xF8) === 0xF0) need = 4;
              if (lead >= 0xC0 && bytes.length - i < need) {
                this.__pending = bytes.slice(i);
                bytes = bytes.slice(0, i);
              }
            }
          }
          if (bytes.length === 0) return '';
          return __csUtf8Decode(__bytesToB64(bytes));
        };
      };

      const __alertWaiters = {};
      let __alertSeq = 0;
      globalThis.alert = function(message) {
        const id = String(++__alertSeq);
        return new Promise(function(resolve) {
          __alertWaiters[id] = resolve;
          __csAlert(id, String(message));
        });
      };
      globalThis.__csAlertDone = function(id) {
        const fn = __alertWaiters[id];
        delete __alertWaiters[id];
        if (fn) fn();
      };

      const __pendingHttp = {};
      let __httpSeq = 0;
      globalThis.__csHttpDone = function(id, responseJson, error) {
        const p = __pendingHttp[id];
        delete __pendingHttp[id];
        if (!p) return;
        if (error) p.reject(new Error(error));
        else p.resolve(responseJson);
      };
      globalThis.csRequest = function(method, url, headersJson, bodyJson) {
        return new Promise(function(resolve, reject) {
          const id = String(++__httpSeq);
          __pendingHttp[id] = { resolve, reject };
          __csHttp(id, String(method), String(url), String(headersJson || ''), String(bodyJson || ''));
        });
      };
      globalThis.csCopyText = function(text) {
        return new Promise(function(resolve) {
          __csCopyTextValue(String(text));
          resolve();
        });
      };

      // crypto.subtle subset (HMAC SHA-256 + digest) used by sample plugins
      globalThis.crypto = globalThis.crypto || {};
      globalThis.crypto.subtle = {
        importKey: async function(format, keyData, alg, extractable, usages) {
          return { __keyData: keyData, __alg: alg };
        },
        sign: async function(alg, key, data) {
          const keyBytes = new Uint8Array(key.__keyData);
          const dataBytes = new Uint8Array(data);
          const outB64 = __csHmacSHA256(__bytesToB64(keyBytes), __bytesToB64(dataBytes));
          return __b64ToBytes(outB64).buffer;
        },
        digest: async function(alg, data) {
          const dataBytes = new Uint8Array(data);
          const outB64 = __csSha256(__bytesToB64(dataBytes));
          return __b64ToBytes(outB64).buffer;
        }
      };

      // Timers
      const __timerFns = {};
      let __timerSeq = 0;
      globalThis.setTimeout = function(fn, ms) {
        const id = ++__timerSeq;
        __timerFns[id] = fn;
        __csSetTimer(id, Number(ms) || 0);
        return id;
      };
      globalThis.clearTimeout = function(id) {
        delete __timerFns[id];
        __csClearTimer(Number(id) || 0);
      };
      globalThis.__csTimerFire = function(id) {
        const fn = __timerFns[id];
        delete __timerFns[id];
        if (typeof fn === 'function') { try { fn(); } catch(e) { console.error(e); } }
      };

      // fetch + streaming body reader
      const __fetchStates = {};
      let __fetchSeq = 0;
      function __concatBytes(chunks) {
        let total = 0;
        for (const c of chunks) total += c.length;
        const out = new Uint8Array(total);
        let offset = 0;
        for (const c of chunks) { out.set(c, offset); offset += c.length; }
        return out;
      }
      function __headersToObject(h) {
        const out = {};
        if (!h) return out;
        if (typeof h.forEach === 'function' && !Array.isArray(h)) {
          h.forEach(function(v, k) { out[String(k)] = String(v); });
        } else if (Array.isArray(h)) {
          for (const pair of h) { if (pair && pair.length >= 2) out[String(pair[0])] = String(pair[1]); }
        } else if (typeof h === 'object') {
          for (const k of Object.keys(h)) out[String(k)] = String(h[k]);
        }
        return out;
      }
      globalThis.fetch = function(input, init) {
        init = init || {};
        const url = typeof input === 'string' ? input : (input && input.url ? input.url : String(input));
        const method = String(init.method || 'GET').toUpperCase();
        const headersObj = __headersToObject(init.headers);
        let body = '';
        if (init.body !== undefined && init.body !== null) {
          if (typeof init.body === 'string') body = init.body;
          else if (init.body instanceof Uint8Array) body = __csUtf8Decode(__bytesToB64(init.body));
          else body = String(init.body);
        }
        return new Promise(function(resolve, reject) {
          const id = String(++__fetchSeq);
          const st = {
            resolve: resolve, reject: reject, responseResolved: false,
            done: false, error: null, response: null,
            byteChunks: [], queue: [], pendingReads: [], waiters: [], aborted: false
          };
          __fetchStates[id] = st;
          __csFetch(id, url, method, JSON.stringify(headersObj), body);
        });
      };
      globalThis.__csFetchResponse = function(id, status, statusText, headersJson) {
        const st = __fetchStates[id];
        if (!st) return;
        let headersObj = {};
        try { headersObj = JSON.parse(headersJson || '{}'); } catch(e) {}
        const lower = {};
        for (const k of Object.keys(headersObj)) lower[k.toLowerCase()] = headersObj[k];
        const headers = {
          get: function(k) { const v = lower[String(k).toLowerCase()]; return v === undefined ? null : v; },
          has: function(k) { return lower[String(k).toLowerCase()] !== undefined; },
          forEach: function(cb) { for (const k of Object.keys(headersObj)) cb(headersObj[k], k, headers); },
          raw: headersObj
        };
        function waitDone() {
          if (st.done) return Promise.resolve();
          return new Promise(function(res) { st.waiters.push(res); });
        }
        const response = {
          ok: status >= 200 && status < 300,
          status: status,
          statusText: statusText,
          headers: headers,
          url: '',
          body: {
            getReader: function() {
              return {
                read: function() {
                  if (st.queue.length > 0) {
                    return Promise.resolve({ done: false, value: st.queue.shift() });
                  }
                  if (st.error) return Promise.reject(new Error(st.error));
                  if (st.done) return Promise.resolve({ done: true, value: undefined });
                  return new Promise(function(resolve, reject) {
                    st.pendingReads.push({ resolve: resolve, reject: reject });
                  });
                },
                releaseLock: function() {},
                cancel: function() { return Promise.resolve(); }
              };
            }
          },
          arrayBuffer: async function() {
            await waitDone();
            if (st.error) throw new Error(st.error);
            return __concatBytes(st.byteChunks).buffer;
          },
          text: async function() {
            await waitDone();
            if (st.error) throw new Error(st.error);
            return __csUtf8Decode(__bytesToB64(__concatBytes(st.byteChunks)));
          },
          json: async function() {
            const t = await response.text();
            return JSON.parse(t);
          }
        };
        st.response = response;
        st.responseResolved = true;
        st.resolve(response);
      };
      globalThis.__csFetchData = function(id, b64) {
        const st = __fetchStates[id];
        if (!st) return;
        const bytes = __b64ToBytes(b64);
        st.byteChunks.push(bytes);
        if (st.pendingReads.length > 0) {
          const p = st.pendingReads.shift();
          p.resolve({ done: false, value: bytes });
        } else {
          st.queue.push(bytes);
        }
      };
      globalThis.__csFetchEnd = function(id, error) {
        const st = __fetchStates[id];
        if (!st) return;
        st.done = true;
        st.error = error && error.length > 0 ? error : null;
        if (!st.responseResolved) {
          st.responseResolved = true;
          st.reject(new Error(st.error || 'Network request failed'));
          st.waiters.forEach(function(w) { w(); });
          delete __fetchStates[id];
          return;
        }
        if (st.error) {
          while (st.pendingReads.length > 0) st.pendingReads.shift().reject(new Error(st.error));
        } else {
          while (st.pendingReads.length > 0) st.pendingReads.shift().resolve({ done: true, value: undefined });
        }
        st.waiters.forEach(function(w) { w(); });
        delete __fetchStates[id];
      };

      globalThis.__csSerialize = function(v) {
        try {
          if (v === undefined) return JSON.stringify({ t: 'undefined' });
          if (typeof v === 'string') return JSON.stringify({ t: 'json', v: v });
          if (v === null || typeof v === 'number' || typeof v === 'boolean') return JSON.stringify({ t: 'json', v: v });
          const json = JSON.stringify(v);
          if (json === undefined) return JSON.stringify({ t: 'json', v: String(v) });
          return '{"t":"json","v":' + json + '}';
        } catch (e) {
          return JSON.stringify({ t: 'json', v: String(v) });
        }
      };
      globalThis.__csAttach = function(p) {
        Promise.resolve(p).then(function(v) {
          __csResolve(__csSerialize(v));
        }, function(e) {
          __csReject(String(e && e.message ? e.message : e));
        });
      };
    })();
    """#
}

// MARK: - Native copy helper needed by prelude

extension ScriptRunner {
    // handled via JS native bridge block below
}
