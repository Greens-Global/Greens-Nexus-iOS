import Foundation

/// Direct uploads to the Nexus Supabase storage, the way the web's
/// `evidenceUpload.js` does it: the file goes straight to a bucket with the
/// project's public anon key, and the API is then told the stored URL (the
/// server refuses any URL that isn't this storage's). Private buckets are
/// read back through the API's `/files/view`.
enum NexusStorage {
    /// The web's `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` for the
    /// environment the app's API points at. Blank until filled in, which
    /// turns uploads off with a clear message rather than a failed request.
    static let supabaseURL = ""
    static let anonKey = ""

    static var isConfigured: Bool { !supabaseURL.isEmpty && !anonKey.isEmpty }

    struct NotConfigured: LocalizedError {
        var errorDescription: String? { "File upload isn't set up in this build yet." }
    }

    /// Uploads `data` to `bucket` under a unique name and returns the
    /// canonical `.../storage/v1/object/public/<bucket>/<path>` URL the
    /// database stores, even for a private bucket.
    static func upload(_ data: Data, name: String, mimeType: String, bucket: String, prefix: String) async throws -> String {
        guard isConfigured else { throw NotConfigured() }
        let base = supabaseURL.hasSuffix("/") ? String(supabaseURL.dropLast()) : supabaseURL
        let ext = (name as NSString).pathExtension.lowercased()
        let path = "\(prefix)-\(Int(Date.now.timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6).lowercased()).\(ext.isEmpty ? "dat" : ext)"
        guard let url = URL(string: "\(base)/storage/v1/object/\(bucket)/\(path)") else { throw NotConfigured() }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(anonKey)", forHTTPHeaderField: "Authorization")
        request.setValue(mimeType, forHTTPHeaderField: "Content-Type")
        request.setValue("max-age=31536000", forHTTPHeaderField: "Cache-Control")
        request.setValue("false", forHTTPHeaderField: "x-upsert")
        let (reply, response) = try await URLSession.shared.upload(for: request, from: data)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw NexusAPIError(status: status, payload: reply) }
        return "\(base)/storage/v1/object/public/\(bucket)/\(path)"
    }
}
