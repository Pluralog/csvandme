import Foundation

// An app extension has no main of its own: the extension runtime takes over
// (Xcode links app extensions with `-e _NSExtensionMain`; SwiftPM builds a normal executable).
@_silgen_name("NSExtensionMain")
func NSExtensionMain(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32

exit(NSExtensionMain(CommandLine.argc, CommandLine.unsafeArgv))
