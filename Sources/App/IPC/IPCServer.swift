import Foundation
import KKCore

/// 监听 Unix domain socket，接收命令行工具的请求。
/// 套接字文件权限 0600，并校验对端 uid，只接受当前用户的连接。
final class IPCServer {
    typealias Handler = @MainActor (CLICommand, @escaping @MainActor (IPCResponse) -> Void) -> Void
    private let queue = DispatchQueue(label: "com.kk.snappin.ipc", attributes: .concurrent)
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func start() throws {
        let url = IPCPaths.socketURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let path = url.path
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw posixError("socket") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            throw NSError(domain: "kkpaste.ipc", code: 1, userInfo: [NSLocalizedDescriptionKey: "套接字路径过长：\(path)"])
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard r == 0 else { throw posixError("bind") }
        chmod(path, 0o600)
        guard listen(fd, 16) == 0 else { throw posixError("listen") }
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in self?.acceptOne() }
        src.resume()
        source = src
        Log.app.info("IPC 已监听 \(path, privacy: .public)")
    }

    func stop() {
        source?.cancel()
        source = nil
        if fd >= 0 { close(fd) }
        fd = -1
        unlink(IPCPaths.socketURL.path)
    }

    private func posixError(_ what: String) -> Error {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: "\(what) 失败：\(String(cString: strerror(errno)))"])
    }

    private func acceptOne() {
        let client = accept(fd, nil, nil)
        guard client >= 0 else { return }
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else {
            close(client)
            return
        }
        var one: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        queue.async { [weak self] in self?.serve(client) }
    }

    private func serve(_ client: Int32) {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        while buffer.count < 1_000_000 {
            let n = read(client, &chunk, chunk.count)
            if n <= 0 { break }
            buffer.append(chunk, count: n)
            if buffer.contains(0x0A) { break }
        }
        guard let line = buffer.split(separator: 0x0A).first,
              let command = try? JSONDecoder().decode(CLICommand.self, from: Data(line)) else {
            respond(client, .failure("无法解析请求（命令行工具与 App 版本不一致？）"))
            return
        }
        let handler = self.handler
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                handler(command) { [weak self] response in
                    self?.queue.async { self?.respond(client, response) }
                }
            }
        }
    }

    private func respond(_ client: Int32, _ response: IPCResponse) {
        if var data = try? JSONEncoder().encode(response) {
            data.append(0x0A)
            data.withUnsafeBytes { raw in
                var off = 0
                while off < raw.count {
                    let n = write(client, raw.baseAddress!.advanced(by: off), raw.count - off)
                    if n <= 0 { break }
                    off += n
                }
            }
        }
        close(client)
    }
}
