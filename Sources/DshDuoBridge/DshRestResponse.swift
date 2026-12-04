import Foundation

/// 通用 HTTP 响应（companion / dsh-go REST 端点用）。
struct DshRestResponse {
    let status: Int
    let data: Data

    var json: Any? { try? JSONSerialization.jsonObject(with: data) }
    var map: [String: Any] { json as? [String: Any] ?? [:] }
    var text: String { String(data: data, encoding: .utf8) ?? "" }

    /// 从响应体里取 dsh-go 风格的错误码（companion/http-xxx）。
    var errorCode: String? {
        let m = map
        return (m["error"] as? [String: Any])?["code"] as? String
            ?? m["code"] as? String
    }
}
