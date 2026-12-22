import ElephantCore
import Foundation
import PhotosUI
import SwiftUI

struct Composer: View {
    let area: Area
    let source: any PostStore
    @Binding var draft: String
    @Binding var images: [Data]
    @Binding var uncertain: Bool
    @Binding var retryAfter: Date?
    let published: (Post) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection: [PhotosPickerItem] = []
    @State private var photoJob = UUID()
    @State private var importing = false
    @State private var sending = false
    @State private var error: String?
    @State private var confirmDiscard = false
    @State private var reviewing = false
    @State private var recent: [Post]?
    @State private var reviewFailed = false

    private var count: Int { PostBody.count(draft) }
    private var blocked: Bool { sending || uncertain }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label(area.name, systemImage: "location").font(.subheadline.weight(.semibold))
                    bodyEditor
                    photoControls
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    if uncertain { uncertainPanel }
                    if sending { ProgressView("글을 올리는 중") }
                    if let retryAfter, retryAfter > Date() {
                        Text("서버가 요청한 대기 시간이 지나면 다시 올릴 수 있어요.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: 620).padding(20)
            }.background(elephantPaper)
                .navigationTitle("동네 글쓰기").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("닫기") { dismiss() }.disabled(sending)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Button("올리기") { send() }.bold()
                                .disabled(blocked || importing || !(10...140).contains(count)
                                          || (retryAfter ?? .distantPast) > context.date)
                        }
                    }
                }
                .interactiveDismissDisabled(sending)
        }
        .onChange(of: selection) { items in importPhotos(items) }
        .onDisappear { photoJob = UUID() }
        .confirmationDialog("작성 중인 글을 버릴까요?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("초안 버리기", role: .destructive) {
                draft = ""; images = []; uncertain = false; dismiss()
            }
        } message: {
            Text("이미 서버에 올라간 글은 삭제되지 않아요.")
        }
    }

    private var bodyEditor: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $draft)
                    .font(.body).frame(minHeight: 160)
                    .scrollContentBackground(.hidden).padding(7)
                    .accessibilityLabel("글 본문")
                    .disabled(blocked)
                if draft.isEmpty {
                    Text("동네에 어떤 일이 있나요?").foregroundStyle(.secondary)
                        .padding(.leading, 12).padding(.top, 15)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            Text("\(count)/140 · 10자 이상").font(.caption)
                .foregroundStyle(count > 140 ? Color.red : Color.secondary)
        }
    }

    private var photoControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("사진 \(images.count)/\(MediaLimit.count)").font(.subheadline.weight(.semibold))
            ForEach(images.indices, id: \.self) { index in
                HStack(spacing: 10) {
                    if let preview = PickerPhoto.display(images[index]) {
                        Image(uiImage: preview).resizable().scaledToFill().frame(width: 64, height: 64)
                            .clipped().clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
                    }
                    Text("사진 \(index + 1)").font(.subheadline)
                    Spacer()
                    Button {
                        images.swapAt(index, index - 1)
                    } label: { Image(systemName: "arrow.up").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("사진 \(index + 1)을 앞으로")
                        .disabled(blocked || importing || index == 0)
                    Button {
                        images.swapAt(index, index + 1)
                    } label: { Image(systemName: "arrow.down").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("사진 \(index + 1)을 뒤로")
                        .disabled(blocked || importing || index == images.count - 1)
                    Button(role: .destructive) {
                        images.remove(at: index)
                    } label: { Image(systemName: "trash").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("사진 \(index + 1) 삭제")
                        .disabled(blocked || importing)
                }.buttonStyle(.borderless)
            }
            HStack {
                PhotosPicker(selection: $selection, maxSelectionCount: max(1, MediaLimit.count - images.count),
                             selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current) {
                    Label("사진 추가", systemImage: "photo")
                }.buttonStyle(.bordered).disabled(blocked || importing || images.count >= MediaLimit.count)
                if importing { ProgressView().accessibilityLabel("사진 불러오는 중") }
            }
        }
    }

    private var uncertainPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("글이 올라갔는지 확인이 필요해요.").font(.headline)
            Text("같은 글이 두 번 올라가지 않도록 먼저 최신 글을 확인해 주세요.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("이 동네 최신 글 확인") { reviewFeed() }.buttonStyle(.bordered).disabled(reviewing)
            if reviewing { ProgressView() }
            if reviewFailed { Text("피드를 확인할 수 없어요. 잠시 후 다시 조회해 주세요.").font(.footnote) }
            if let recent {
                if recent.isEmpty { Text("현재 동네 피드가 비어 있어요.").font(.subheadline) }
                ForEach(recent) { post in Text(verbatim: post.body).font(.subheadline).padding(.vertical, 4) }
                Button("피드를 확인했고 다시 작성할게요") {
                    uncertain = false; error = nil; self.recent = nil
                }
            }
            Button("초안 버리기", role: .destructive) { confirmDiscard = true }.disabled(reviewing)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func importPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty, !blocked, !importing else { return }
        let remaining = MediaLimit.count - images.count
        guard items.count <= remaining else { selection = []; return }
        let job = UUID(); photoJob = job; importing = true; error = nil
        Task { @MainActor in
            defer { if photoJob == job { importing = false; selection = [] } }
            do {
                var incoming = [Data]()
                for item in items {
                    guard photoJob == job else { return }
                    guard let photo = try await item.loadTransferable(type: PickerPhoto.self)
                    else { throw PostFailure.invalidInput }
                    incoming.append(photo.jpeg)
                }
                if photoJob == job { images.append(contentsOf: incoming) }
            } catch {
                if photoJob == job { self.error = "사진을 읽지 못했어요. 기존 첨부는 그대로 남겨뒀어요." }
            }
        }
    }

    private func reviewFeed() {
        guard !reviewing else { return }
        reviewing = true; reviewFailed = false
        Task { @MainActor in
            defer { reviewing = false }
            do { recent = try await source.feed(area) }
            catch { recent = nil; reviewFailed = true }
        }
    }

    private func send() {
        guard !blocked, !importing, PostBody.valid(draft), (retryAfter ?? .distantPast) <= Date() else { return }
        sending = true; error = nil
        let text = draft, attachments = images
        Task { @MainActor in
            defer { sending = false }
            do {
                let post = try await source.publish(area: area, body: text, images: attachments)
                draft = ""; images = []
                published(post)
            } catch let failure as PostFailure {
                switch failure {
                case .uncertain: uncertain = true
                case .unauthorized: error = "데모 연결을 확인해 주세요. 초안은 그대로 남아 있어요."
                case .rejected(413): error = "사진이 너무 커요. 다른 사진을 고르거나 사진을 빼 주세요."
                case .rateLimited(let date):
                    retryAfter = date
                    error = "요청이 많아요. 잠시 후 다시 시도해 주세요."
                default: error = "글을 올리지 못했어요. 내용이나 사진을 확인해 주세요."
                }
            } catch {
                self.error = "글을 올리지 못했어요. 초안은 그대로 남아 있어요."
            }
        }
    }
}
