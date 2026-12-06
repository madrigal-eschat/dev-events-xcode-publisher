import DevEventsCore
import Foundation
import Testing

@testable import DevEventsXcode

struct InstallersTests {
    @Test func behaviorScriptRunsTheCLIWithItsEvent() {
        let script = Installers.behaviorScript(.testFailed, executable: "/opt/it's here/devevents-xcode")
        #expect(script.hasPrefix("#!/bin/sh\n"))
        #expect(script.contains(#"Testing > Fails"#))
        #expect(script.contains(#"exec '/opt/it'\''s here/devevents-xcode' behavior test-failed"#))
        #expect(Installers.behaviorScriptName(.buildStarted) == "build-started.sh")
    }

    @Test func behaviorScriptRunsUnderShell() throws {
        let directory = try TemporaryDirectory()
        try directory.write("fake", "#!/bin/sh\necho \"$@\"\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: "\(directory.path)/fake")
        try directory.write("s.sh", Installers.behaviorScript(.buildSucceeded, executable: "\(directory.path)/fake"))
        let output = ProcessRunner.output("/bin/sh", ["\(directory.path)/s.sh"])
        #expect(output == Data("behavior build-succeeded\n".utf8))
    }

    @Test func lldbScriptQuotesExecutableAndFiltersBreakpoints() {
        let script = Installers.lldbScript(executable: #"/a\b'c/devevents-xcode"#)
        #expect(script.contains(#"EXECUTABLE = '/a\\b\'c/devevents-xcode'"#))
        #expect(script.contains("class BreakpointHook:"))
        #expect(script.contains("lldb.eStopReasonBreakpoint"))
        #expect(script.contains("start_new_session=True"))
        #expect(
            Installers.lldbInitLines(scriptPath: "/p/devevents_lldb.py")
                == "command script import '/p/devevents_lldb.py'\ntarget stop-hook add -P devevents_lldb.BreakpointHook"
        )
    }

    @Test func lldbScriptIsValidPython() throws {
        let directory = try TemporaryDirectory()
        try directory.write("devevents_lldb.py", Installers.lldbScript(executable: "/x"))
        let output = ProcessRunner.output(
            "/usr/bin/python3",
            ["-I", "-c", "import ast,sys; ast.parse(open(sys.argv[1]).read())", "\(directory.path)/devevents_lldb.py"])
        #expect(output != nil)
    }

    @Test func launchAgentRunsWatch() throws {
        let data = Installers.launchAgentPlist(executable: "/bin/devevents-xcode", logFile: "/l.log")
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["Label"] as? String == "com.github.madrigal-eschat.dev-events-xcode")
        #expect(plist["ProgramArguments"] as? [String] == ["/bin/devevents-xcode", "watch"])
        #expect(plist["KeepAlive"] as? Bool == true)
        #expect(plist["StandardErrorPath"] as? String == "/l.log")
    }
}
