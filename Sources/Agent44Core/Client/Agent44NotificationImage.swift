import Foundation

#if canImport(UserNotifications) && !os(tvOS)
    import UserNotifications

    /// Shows a push campaign's image. iOS only draws an image in a notification when the
    /// app's **Notification Service Extension** attaches it, so call this from yours
    /// (the extension links `Agent44Core`, which is Foundation only):
    ///
    /// ```swift
    /// override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
    ///     Agent44NotificationImage.attach(to: request, contentHandler: contentHandler)
    /// }
    /// ```
    ///
    /// A notification that isn't agent44's, has no image, or whose image can't be
    /// downloaded in time is delivered as it came.
    public enum Agent44NotificationImage {
        /// The largest image attached (APNs' own limit for images is 10 MB).
        static let maxBytes = 10 * 1024 * 1024

        /// Downloads the campaign's image (`a44_image`) and hands `contentHandler` the
        /// notification with it attached, or unchanged when there's nothing to attach.
        public static func attach(to request: UNNotificationRequest, session: URLSession = .shared, contentHandler: @escaping (UNNotificationContent) -> Void) {
            guard let url = Agent44PushPayload.imageURL(request.content.userInfo),
                let content = request.content.mutableCopy() as? UNMutableNotificationContent
            else {
                contentHandler(request.content)
                return
            }
            let task = session.downloadTask(with: url) { file, response, _ in
                defer { contentHandler(content) }
                guard let file, let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }
                let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
                guard size > 0, size <= maxBytes else { return }
                // The attachment's type is read from the file's extension.
                let type = fileExtension(mimeType: http.mimeType, url: url)
                let target = FileManager.default.temporaryDirectory.appendingPathComponent("a44-\(UUID().uuidString).\(type)")
                do {
                    try FileManager.default.moveItem(at: file, to: target)
                    content.attachments = [try UNNotificationAttachment(identifier: "a44_image", url: target)]
                } catch {
                    try? FileManager.default.removeItem(at: target)
                }
            }
            task.resume()
        }

        static func fileExtension(mimeType: String?, url: URL) -> String {
            switch mimeType?.lowercased() {
            case "image/png": return "png"
            case "image/gif": return "gif"
            case "image/jpeg", "image/jpg": return "jpg"
            default:
                let ext = url.pathExtension.lowercased()
                return ["png", "gif", "jpg", "jpeg"].contains(ext) ? ext : "jpg"
            }
        }
    }
#endif
