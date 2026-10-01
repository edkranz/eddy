import SwiftUI

struct GTGProgramDetailView: View {
    let program: GTGProgram
    var body: some View { GTGProgramEditorView(program: program) }
}
