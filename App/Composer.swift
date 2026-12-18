import ElephantCore
import Foundation
import PhotosUI
import SwiftUI

struct Composer: View {
    let area: Area
    let source: any PostStore
    @Binding var draft: String
    @Binding var jpeg: Data?
    @Binding var uncertain: Bool
    @Binding var retryAfter: Date?
    let published: (Post) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection: PhotosPickerItem?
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
        .onChange(of: selection) { item in importPhoto(item) }
        .onDisappear { photoJob = UUID() }
        .confirmationDialog("작성 중인 글을 버릴까요?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("초안 버리기", role: .destructive) {
                draft = ""; jpeg = nil; uncertain = false; dismiss()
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
            if let jpeg, let preview = PickerPhoto.display(jpeg) {
                Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityLabel("선택한 사진 미리보기")
            }
            HStack {
                PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                    Label(jpeg == nil ? "사진 추가" : "사진 바꾸기", systemImage: "photo")
                }.buttonStyle(.bordered).disabled(blocked || importing)
                if jpeg != nil {
                    Button("제거", role: .destructive) {
                        photoJob = UUID(); selection = nil; jpeg = nil; importing = false
                    }.disabled(blocked || importing)
                }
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

    private func importPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        let job = UUID(); photoJob = job; importing = true; error = nil
        Task { @MainActor in
            defer { if photoJob == job { importing = false; selection = nil } }
            do {
                guard let photo = try await item.loadTransferable(type: PickerPhoto.self) else { throw PostFailure.invalidInput }
                if photoJob == job { jpeg = photo.jpeg }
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
        let text = draft, image = jpeg
        Task { @MainActor in
            defer { sending = false }
            do {
                let post = try await source.publish(area: area, body: text, jpeg: image)
                draft = ""; jpeg = nil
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
