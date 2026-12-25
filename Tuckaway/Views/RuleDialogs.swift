import SwiftUI

/// Something that would let Tuckaway into folders a rule protects, waiting for the user to confirm.
struct Loosening {
    enum Change {
        case turnOff, delete
        case limit(Set<String>)
    }

    let entry: RuleStore.Entry
    let change: Change

    var title: String {
        switch change {
        case .turnOff: "Turn off “\(entry.name)”?"
        case .delete: "Delete “\(entry.name)”?"
        case .limit(let paths): "Use “\(entry.name)” only in \(RuleFolderItems.summary(paths))?"
        }
    }

    var button: String {
        switch change {
        case .turnOff: "Turn Off"
        case .delete: "Delete Rule"
        case .limit: "Use Only There"
        }
    }
}

extension View {
    /// The rule editor, the question before protection is loosened, and errors.
    /// The list and a rule's page each need their own: SwiftUI shows nothing for a page that another one covers.
    func ruleDialogs(model: AppModel, draft: Binding<RuleDraft?>, loosening: Binding<Loosening?>, error: Binding<String?>) -> some View {
        modifier(RuleDialogs(model: model, draft: draft, loosening: loosening, error: error))
    }
}

private struct RuleDialogs: ViewModifier {
    let model: AppModel
    @Binding var draft: RuleDraft?
    @Binding var loosening: Loosening?
    @Binding var error: String?

    func body(content: Content) -> some View {
        content
            .sheet(item: $draft) { draft in
                RuleEditor(model: model, draft: draft)
            }
            .confirmationDialog(
                loosening?.title ?? "",
                isPresented: Binding(get: { loosening != nil }, set: { if !$0 { loosening = nil } }),
                presenting: loosening
            ) { loosening in
                Button(loosening.button, role: .destructive) {
                    switch loosening.change {
                    case .turnOff: model.setRule(loosening.entry, isOn: false)
                    case .delete:
                        do { try model.deleteRule(loosening.entry) } catch { self.error = error.localizedDescription }
                    case .limit(let paths): model.setFolders(paths, for: loosening.entry)
                    }
                }
            } message: { _ in
                Text("Tuckaway may start moving files this rule protects now.")
            }
            .alert("Couldn’t Change the Rule", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            } message: {
                Text(error ?? "")
            }
    }
}
