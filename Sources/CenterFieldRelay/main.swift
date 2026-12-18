import CenterFieldCore
import Foundation

do {
    let args = CommandLine.arguments
    guard args.count == 6, let parent = Int32(args[4]), let token = UUID(uuidString: args[5]) else {
        throw FieldError("CenterField starts this helper automatically.")
    }
    try RelayService.serve(name: args[1], uid: args[2], clockUID: args[3], parent: parent, token: token)
} catch {
    FileHandle.standardError.write(Data(error.localizedDescription.utf8))
    exit(1)
}
