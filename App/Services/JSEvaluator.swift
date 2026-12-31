import Foundation
import JavaScriptCore

enum JSEvaluator {
    static func evaluate(_ code: String, timeoutSeconds: Double = 3.0) async -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Error: JavaScript code is empty." }

        return await withCheckedContinuation { continuation in
            let lock = NSLock()
            var finished = false

            let finish: (String) -> Void = { result in
                lock.lock()
                let shouldResume = !finished
                finished = true
                lock.unlock()
                if shouldResume {
                    let clipped = result.count > 1500 ? String(result.prefix(1500)) + "…" : result
                    continuation.resume(returning: clipped)
                }
            }

            DispatchQueue.global(qos: .userInitiated).async {
                guard let context = JSContext() else {
                    finish("Error: Could not initialize JavaScriptCore context.")
                    return
                }

                var logs: [String] = []
                var lastException: String? = nil

                context.exceptionHandler = { _, exception in
                    lastException = exception?.toString() ?? "Unknown JavaScript error"
                }

                let logBlock: @convention(block) (JSValue) -> Void = { val in
                    logs.append(val.toString() ?? "undefined")
                }
                context.setObject(logBlock, forKeyedSubscript: "__locallyLog" as NSString)

                let preamble = """
                var console = {
                    log: function() {
                        var parts = [];
                        for (var i = 0; i < arguments.length; i++) {
                            var v = arguments[i];
                            parts.push((typeof v === 'object' && v !== null) ? JSON.stringify(v) : String(v));
                        }
                        __locallyLog(parts.join(' '));
                    },
                    error: function() {
                        var parts = [];
                        for (var i = 0; i < arguments.length; i++) { parts.push(String(arguments[i])); }
                        __locallyLog('ERROR: ' + parts.join(' '));
                    }
                };
                """
                context.evaluateScript(preamble)
                let result = context.evaluateScript(trimmed)

                if let err = lastException {
                    finish("Error: \(err)")
                    return
                }

                var lines: [String] = []
                if !logs.isEmpty {
                    lines.append(logs.joined(separator: "\n"))
                }
                if let result, !result.isUndefined {
                    let rendered: String
                    if result.isObject && !result.isArray && !result.isString && !result.isDate {
                        rendered = context.objectForKeyedSubscript("JSON")?
                            .invokeMethod("stringify", withArguments: [result])?
                            .toString() ?? (result.toString() ?? "undefined")
                    } else if result.isArray {
                        rendered = context.objectForKeyedSubscript("JSON")?
                            .invokeMethod("stringify", withArguments: [result])?
                            .toString() ?? (result.toString() ?? "[]")
                    } else {
                        rendered = result.toString() ?? "undefined"
                    }
                    if rendered != "undefined" {
                        lines.append(logs.isEmpty ? rendered : "Result: \(rendered)")
                    }
                }
                finish(lines.isEmpty ? "(completed with no output)" : lines.joined(separator: "\n"))
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds) {
                finish("Error: JavaScript execution timed out after \(Int(timeoutSeconds))s.")
            }
        }
    }
}
