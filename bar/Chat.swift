// The Chat tab: ask about your notes, beside the page you are writing.
import SwiftUI

struct Said: Identifiable, Equatable {
    struct Source: Equatable { let key, title: String }
    let id = UUID()
    var question: String
    var answer: String?
    var failed: String?
    var sources: [Source] = []
}

struct Tabs: View {
    @ObservedObject var model: Model
    @ObservedObject var player: Player

    var body: some View {
        let z = model.zoom
        HStack(spacing: 3 * z) {
            ForEach(Array(Tab.allCases.enumerated()), id: \.element) { i, tab in
                let picked = model.tab == tab
                Button { model.show(tab) } label: {
                    HStack(spacing: 5 * z) {
                        Image(systemName: tab.symbol).font(.system(size: 11 * z, weight: .medium))
                        Text(tab.rawValue).font(.system(size: 12.5 * z, weight: picked ? .semibold : .medium))
                        if (tab == .chat && model.answered) || (tab == .youtube && player.playing) {
                            Circle().fill(Color(Theme.good)).frame(width: 5 * z, height: 5 * z)
                        }
                    }
                    .foregroundStyle(Color(picked ? Theme.ink : Theme.soft)).lineLimit(1)
                    .frame(maxWidth: .infinity).frame(height: 28 * z)
                    .background(RoundedRectangle(cornerRadius: 7 * z).fill(picked ? Color(Theme.picked) : .clear)
                        .shadow(color: .black.opacity(picked ? 0.1 : 0), radius: 2, y: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("\(tab.rawValue) (⌘\(i + 1))")
                .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
        .padding(3 * z)
        .background(RoundedRectangle(cornerRadius: 10 * z).fill(Color(Theme.hover)))
        .animation(.easeOut(duration: 0.16), value: model.tab)
    }
}

struct ChatView: View {
    @ObservedObject var model: Model
    @FocusState private var typing: Bool

    var body: some View {
        let z = model.zoom
        VStack(spacing: 0) {
            if model.talk.isEmpty { start } else { talk }
            composer.padding(EdgeInsets(top: 6 * z, leading: 10 * z, bottom: 10 * z, trailing: 10 * z))
        }
        .onChange(of: typing) { model.chatting = typing }
        .onChange(of: model.chatFocus) { DispatchQueue.main.async { typing = true } }
        .onAppear { DispatchQueue.main.async { typing = true } }
        .onDisappear { model.chatting = false }
    }

    private var ideas: [String] {
        model.current == nil ? ["What should I do next?", "Make a study plan from my notes", "What is coming up this week?"]
            : ["Summarize this note", "Make a to-do list from this note", "Ask me 5 questions about this note"]
    }

    private var start: some View {
        let z = model.zoom
        return ScrollView {
            VStack(alignment: .leading, spacing: 2 * z) {
                Text("Ask your notes").font(.system(size: 16 * z, weight: .semibold, design: .serif)).foregroundStyle(Color(Theme.ink))
                    .padding(EdgeInsets(top: 14 * z, leading: 8 * z, bottom: 6 * z, trailing: 8 * z))
                ForEach(ideas, id: \.self) { idea in
                    Row(z: z, picked: false, lit: false) { model.ask(idea) } content: { z in
                        HStack(spacing: 8 * z) {
                            Text(idea).font(.system(size: 13 * z)).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right").font(.system(size: 10 * z)).foregroundStyle(Color(Theme.soft))
                        }
                    }
                }
                Text(model.useNotes ? "Google reads the notes it needs, never your password files or /private notes." : "Your notes stay out of this chat.")
                    .font(.system(size: 11.5 * z)).foregroundStyle(Color(Theme.soft)).lineSpacing(2)
                    .padding(EdgeInsets(top: 10 * z, leading: 8 * z, bottom: 8 * z, trailing: 8 * z))
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10 * z)
        }
        .frame(maxHeight: .infinity)
    }

    private var talk: some View {
        let z = model.zoom
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 14 * z) {
                    ForEach(model.talk) { said in turn(said).id(said.id) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(EdgeInsets(top: 4 * z, leading: 14 * z, bottom: 4 * z, trailing: 14 * z))
            }
            .onAppear { reader.scrollTo("end", anchor: .bottom) }
            .onChange(of: model.talk) {  // a new question goes to the top, so a long answer is read from its start
                guard let last = model.talk.last else { return }
                withAnimation(.smooth(duration: 0.25)) { reader.scrollTo(last.id, anchor: .top) }
            }
        }
        .frame(maxHeight: .infinity).padding(.top, 8 * z)
    }

    private func turn(_ said: Said) -> some View {
        let z = model.zoom
        return VStack(alignment: .leading, spacing: 8 * z) {
            Text(said.question).font(.system(size: 13 * z)).textSelection(.enabled)
                .padding(.horizontal, 10 * z).padding(.vertical, 7 * z)
                .background(RoundedRectangle(cornerRadius: 10 * z).fill(Color(Theme.picked)))
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 28 * z)
            if let answer = said.answer {
                Text(answer).font(.system(size: 13 * z)).lineSpacing(3 * z).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(said.sources, id: \.key) { source in
                    Button { model.openNote(source.key) } label: {
                        HStack(spacing: 6 * z) {
                            RoundedRectangle(cornerRadius: 1.5).fill(Color(model.notes.first { $0.key == source.key }?.color ?? Theme.soft)).frame(width: 4 * z, height: 11 * z)
                            Text(source.title).font(.system(size: 12 * z, weight: .medium)).lineLimit(1)
                        }
                        .padding(.horizontal, 8 * z).frame(height: 24 * z)
                        .background(RoundedRectangle(cornerRadius: 7 * z).fill(Color(Theme.hover))).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Open this note")
                }
                HStack(spacing: 2 * z) {
                    small("Save as note") { model.keep(said) }
                    small("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(answer, forType: .string) }
                }
                .padding(.leading, -7 * z)
            } else if let failed = said.failed {
                Text(failed).font(.system(size: 13 * z)).foregroundStyle(Color(Theme.secret)).fixedSize(horizontal: false, vertical: true)
                small("Try again") { model.askAgain() }.padding(.leading, -7 * z)
            } else {
                HStack(spacing: 7 * z) {
                    if model.chatNotice.isEmpty { ProgressView().controlSize(.mini) }
                    Text(model.chatNotice.isEmpty ? "Thinking…" : model.chatNotice)
                        .font(.system(size: 12.5 * z, weight: model.chatNotice.isEmpty ? .regular : .semibold))
                        .foregroundStyle(Color(model.chatNotice.isEmpty ? Theme.soft : Theme.secret))
                }
            }
        }
        .foregroundStyle(Color(Theme.ink)).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func small(_ name: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(name).font(.system(size: 11.5 * model.zoom, weight: .medium)).foregroundStyle(Color(Theme.soft))
                .padding(.horizontal, 7 * model.zoom).frame(height: 22 * model.zoom).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var composer: some View {
        let z = model.zoom
        return VStack(alignment: .leading, spacing: 5 * z) {
            TextField("Ask anything", text: $model.question, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13 * z)).foregroundStyle(Color(Theme.ink)).lineLimit(1...5)
                .focused($typing)
                .onSubmit { model.ask(model.question); typing = true }
                .onKeyPress(.escape) { model.focusPage(); return .handled }
                .onExitCommand { model.focusPage() }
                .padding(.horizontal, 3 * z).padding(.top, 2 * z)
            HStack(spacing: 2 * z) {
                Button { model.useNotes.toggle() } label: {
                    HStack(spacing: 5 * z) {
                        Image(systemName: model.useNotes ? "checkmark.circle.fill" : "circle").foregroundStyle(Color(model.useNotes ? Theme.good : Theme.soft))
                        Text("My notes").foregroundStyle(Color(Theme.soft))
                    }
                    .font(.system(size: 11.5 * z, weight: .medium)).frame(height: 24 * z).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Let the AI read your notes for the answer")
                .accessibilityAddTraits(model.useNotes ? .isSelected : [])
                Spacer(minLength: 0)
                if !model.talk.isEmpty { Tool(symbol: "trash", name: "Clear this chat", z: z) { model.clearTalk() }.disabled(model.asking) }
                Button { model.ask(model.question) } label: {
                    Image(systemName: "arrow.up").font(.system(size: 11 * z, weight: .bold)).foregroundStyle(Color(Theme.onInk))
                        .frame(width: 24 * z, height: 24 * z).background(Circle().fill(Color(Theme.ink))).contentShape(Circle())
                }
                .buttonStyle(.plain).help("Ask (Return)").accessibilityLabel("Ask")
                .disabled(!model.canAsk).opacity(model.canAsk ? 1 : 0.3)
            }
        }
        .padding(EdgeInsets(top: 7 * z, leading: 8 * z, bottom: 6 * z, trailing: 7 * z))
        .background(RoundedRectangle(cornerRadius: 11 * z).fill(Color(Theme.sheet)))
        .overlay(RoundedRectangle(cornerRadius: 11 * z).strokeBorder(Color(typing ? Theme.soft : Theme.edge), lineWidth: typing ? 1.5 : 1))
    }
}
