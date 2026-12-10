import Foundation
import Darwin
import Security
import Bootstrap

enum Refused: Error { case identity, signature, arguments }

func metadata(_ pid: pid_t) throws -> [String: Any] {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
          info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(), info.pbi_status != 5,
          info.pbi_start_tvsec > 0, proc_pidpath(pid, &path, UInt32(path.count)) > 0 else {
        throw Refused.identity
    }
    return ["pid": Int(pid), "parentPID": Int(info.pbi_ppid),
            "startSeconds": info.pbi_start_tvsec, "startMicroseconds": info.pbi_start_tvusec,
            "executable": String(cString: path)]
}

func identity(_ pid: pid_t) throws -> [String: Any] {
    let before = try metadata(pid)
    var guest: SecCode?
    var requirement: SecRequirement?
    let text = "identifier \"com.ambrion.sillcanvas.mac\" and anchor apple generic and certificate leaf[subject.OU] = \"ZPTXHJ866D\""
    guard SecCodeCopyGuestWithAttributes(nil,
              [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary, [], &guest) == errSecSuccess,
          let guest,
          SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
          let requirement,
          SecCodeCheckValidity(guest, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess else {
        throw Refused.signature
    }
    var running: SecStaticCode?
    var raw: CFDictionary?
    guard SecCodeCopyStaticCode(guest, [], &running) == errSecSuccess, let running,
          SecCodeCopySigningInformation(running, SecCSFlags(rawValue: kSecCSSigningInformation), &raw) == errSecSuccess,
          let value = raw as? [String: Any], let cdhash = value[kSecCodeInfoUnique as String] as? Data,
          !cdhash.isEmpty,
          NSDictionary(dictionary: before).isEqual(to: try metadata(pid)),
          SecCodeCheckValidity(guest, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess else {
        throw Refused.signature
    }
    var result = before
    result["signature"] = ["CDHash": cdhash.map { String(format: "%02x", $0) }.joined(),
        "identifier": value[kSecCodeInfoIdentifier as String] as? String ?? "",
        "team": value[kSecCodeInfoTeamIdentifier as String] as? String ?? "",
        "dynamicValidityVerified": true]
    return result
}

func denied(_ value: Int32) -> Bool { value == EPERM || value == EACCES }

func negative(_ outside: String, _ sentinel: String) -> [String: Any] {
    let writeFD = open(outside, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    let writeDenied = writeFD == -1 && denied(errno)
    if writeFD >= 0 { close(writeFD) }
    let readFD = open(sentinel, O_RDONLY | O_NOFOLLOW)
    let readDenied = readFD == -1 && denied(errno)
    if readFD >= 0 { close(readFD) }
    let networkFD = socket(AF_INET, SOCK_STREAM, 0)
    var networkDenied = networkFD == -1 && denied(errno)
    if networkFD >= 0 {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(9).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(networkFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        networkDenied = rc == -1 && denied(errno)
        close(networkFD)
    }
    var child: pid_t = 0
    let executable = strdup("/usr/bin/true")!
    defer { free(executable) }
    var args: [UnsafeMutablePointer<CChar>?] = [executable, nil]
    let rc = posix_spawn(&child, executable, nil, nil, &args, environ)
    if rc == 0 { var status: Int32 = 0; _ = waitpid(child, &status, 0) }
    var machLookupResults: [String: [String: Any]] = [:]
    for service in ["com.apple.securityd", "com.apple.cfprefsd.agent", "com.apple.cfprefsd.daemon",
                    "com.apple.windowserver", "com.apple.windowserver.active"] {
        var port: mach_port_t = 0
        let status = service.withCString { bootstrap_look_up(bootstrap_port, $0, &port) }
        if status == BOOTSTRAP_SUCCESS {
            _ = mach_port_deallocate(mach_task_self_, port)
        }
        machLookupResults[service] = ["status": Int(status), "denied": status == BOOTSTRAP_NOT_PRIVILEGED]
    }
    return ["outsideWriteDenied": writeDenied, "outsideReadDenied": readDenied,
            "loopbackTCPDenied": networkDenied, "otherExecDenied": denied(rc),
            "machLookupResults": machLookupResults]
}

do {
    let args = CommandLine.arguments
    let result: [String: Any]
    if args.count == 4 && args[1] == "--negative" {
        result = negative(args[2], args[3])
    } else if args.count == 3, let pid = Int32(args[2]), ["--metadata", "--identity"].contains(args[1]) {
        result = try args[1] == "--metadata" ? metadata(pid) : identity(pid)
    } else { throw Refused.arguments }
    let bytes = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    FileHandle.standardOutput.write(bytes + Data([10]))
} catch {
    FileHandle.standardOutput.write(Data("{\"state\":\"refused\"}\n".utf8))
    exit(2)
}
