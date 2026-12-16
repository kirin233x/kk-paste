import Foundation

// kkpaste 命令行工具：把命令通过 Unix domain socket 转发给正在运行的 kkpaste.app。

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(code)
}

func connectSocket() -> Int32? {
    let path = IPCPaths.socketURL.path
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
        fail("套接字路径过长：\(path)")
    }
    withUnsafeMutableBytes(of: &addr.sun_path) { raw in
        raw.copyBytes(from: bytes)
        raw[bytes.count] = 0
    }
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let r = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    if r != 0 {
        close(fd)
        return nil
    }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    return fd
}

func launchApp() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-g", "-b", "com.kk.snappin"]
    try? p.run()
    p.waitUntilExit()
}

let args = Array(CommandLine.arguments.dropFirst())
let command: CLICommand
do {
    command = try CLIParser.parse(args, cwd: FileManager.default.currentDirectoryPath)
} catch let e as CLIError {
    let isHelp = args.first.map { ["help", "-h", "--help"].contains($0) } ?? false
    if isHelp {
        print(e.message)
        exit(0)
    }
    fail(e.message, code: 64)
} catch {
    fail(error.localizedDescription, code: 64)
}

var fd = connectSocket()
if fd == nil {
    // App 未运行时尝试启动并等待最多 8 秒
    launchApp()
    for _ in 0..<40 where fd == nil {
        usleep(200_000)
        fd = connectSocket()
    }
}
guard let sock = fd else {
    fail("无法连接 kkpaste：请确认 kkpaste.app 已启动（\(IPCPaths.socketURL.path)）", code: 2)
}

var payload: Data
do {
    payload = try JSONEncoder().encode(command)
} catch {
    fail("无法编码请求：\(error.localizedDescription)")
}
payload.append(0x0A)
let sent = payload.withUnsafeBytes { raw -> Int in
    var off = 0
    while off < raw.count {
        let n = write(sock, raw.baseAddress!.advanced(by: off), raw.count - off)
        if n <= 0 { return -1 }
        off += n
    }
    return off
}
guard sent == payload.count else { fail("发送请求失败") }

var buffer = Data()
var chunk = [UInt8](repeating: 0, count: 65536)
while true {
    let n = read(sock, &chunk, chunk.count)
    if n <= 0 { break }
    buffer.append(chunk, count: n)
    if buffer.last == 0x0A { break }
}
close(sock)

guard let line = buffer.split(separator: 0x0A).first,
      let response = try? JSONDecoder().decode(IPCResponse.self, from: Data(line)) else {
    fail("kkpaste 没有返回有效的结果")
}
if response.ok {
    print(response.output ?? response.message)
    exit(0)
} else {
    fail(response.message)
}
