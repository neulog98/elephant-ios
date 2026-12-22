import ElephantCore
import SwiftUI
import UIKit

let elephantInk = Color.primary
let elephantMint = Color(red: 0.04, green: 0.38, blue: 0.28)
let elephantPaper = Color(uiColor: .systemBackground)

struct NeighborhoodView: View {
    private enum Sheet: String, Identifiable {
        case area, composer, connection
        var id: String { rawValue }
    }

    @State private var activeSheet: Sheet?
    @State private var area: Area = .sillim
    @State private var demo = DemoPosts()
    @State private var live: RemotePosts?
    @State private var sourceRevision = UUID()
    @State private var pendingRequest: UUID?
    @State private var posts: [Post] = []
    @State private var loading = true
    @State private var error: String?
    @State private var draft = ""
    @State private var draftPhotos: [Data] = []
    @State private var uncertainAreas: Set<Area> = []
    @State private var retryAfter: Date?

    private var store: any PostStore {
        if let live { return live }
        return demo
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("우리 동네 소식").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Text(live == nil ? "샘플 피드 · 게시글은 앱을 닫으면 사라져요" : "\(area.name) 최신 글")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.padding(.horizontal, 20).padding(.vertical, 18)
                    Divider()
                    if loading && posts.isEmpty {
                        ProgressView("불러오는 중").frame(maxWidth: .infinity).padding(36)
                    } else if let error, posts.isEmpty {
                        emptyPanel("wifi.exclamationmark", error, retry: true)
                    } else if posts.isEmpty {
                        emptyPanel("text.bubble", "아직 동네에 올라온 글이 없어요.")
                    } else {
                        if let error {
                            Text(error).font(.footnote).foregroundStyle(.secondary).padding(16)
                        }
                        ForEach(posts) { post in
                            PostRow(post: post, store: store).padding(.horizontal, 20).padding(.vertical, 15)
                            Divider().padding(.leading, 20)
                        }.id(sourceRevision)
                    }
                }.frame(maxWidth: 620)
            }
            .background(elephantPaper)
            .refreshable { await reload() }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Spacer()
                    Button { activeSheet = .composer } label: {
                        Label("글쓰기", systemImage: "square.and.pencil")
                            .font(.subheadline.bold()).padding(.horizontal, 21).padding(.vertical, 13)
                            .foregroundStyle(.white).background(elephantMint, in: Capsule())
                    }
                }.padding(.horizontal, 20).padding(.vertical, 8).background(.regularMaterial)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Button { activeSheet = .area } label: {
                        HStack(spacing: 5) {
                            Text(area.name).font(.headline)
                            Image(systemName: "chevron.down").font(.caption2.bold())
                        }.foregroundStyle(elephantInk)
                    }.disabled(!uncertainAreas.isEmpty).accessibilityLabel("동네 선택, \(area.name)")
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Text("동네 한 줄").font(.subheadline.weight(.semibold))
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("데모") { activeSheet = .connection }.font(.footnote).disabled(!uncertainAreas.isEmpty)
                }
            }
            .task(id: RefreshKey(area: area, source: sourceRevision)) { await reload() }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .area: AreaSheet(current: area) { newArea in
                    if newArea != area { pendingRequest = nil; posts = []; loading = true; error = nil; area = newArea }
                    activeSheet = nil
                }
                case .composer:
                    Composer(area: area, source: store, draft: $draft, images: $draftPhotos,
                             uncertain: uncertainBinding(area), retryAfter: $retryAfter) { newPost in
                        posts.removeAll { $0.id == newPost.id }
                        posts.insert(newPost, at: 0)
                        if posts.count > 20 { posts.removeLast() }
                        activeSheet = nil
                        Task { await reload() }
                    }
                case .connection:
                    ConnectionSheet(isConnected: live != nil) { newConnection in
                        pendingRequest = nil; posts = []; loading = true; error = nil; retryAfter = nil; live = newConnection
                        sourceRevision = UUID()
                        activeSheet = nil
                    }
                    .presentationDetents([.medium, .large])
                }
            }
        }.tint(elephantMint)
    }

    private struct RefreshKey: Hashable { let area: Area; let source: UUID }

    private func uncertainBinding(_ area: Area) -> Binding<Bool> {
        Binding(get: { uncertainAreas.contains(area) }, set: {
            if $0 { uncertainAreas.insert(area) } else { uncertainAreas.remove(area) }
        })
    }

    @MainActor private func reload() async {
        let id = UUID(), area = self.area, source = store
        pendingRequest = id; loading = true
        do {
            let items = try await source.feed(area)
            guard pendingRequest == id, self.area == area, !Task.isCancelled else { return }
            posts = items; error = nil; loading = false
        } catch {
            guard pendingRequest == id, self.area == area, !Task.isCancelled else { return }
            self.error = (error as? PostFailure) == .unauthorized
                ? "데모 연결과 토큰을 확인해 주세요." : "동네 글을 불러오지 못했어요."
            loading = false
        }
    }

    private func emptyPanel(_ icon: String, _ message: String, retry: Bool = false) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.title2)
            Text(message).font(.subheadline)
            if retry { Button("다시 불러오기") { Task { await reload() } }.buttonStyle(.bordered) }
        }.foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(32)
    }
}

private struct PostRow: View {
    let post: Post
    let store: any PostStore
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle").font(.title3).foregroundStyle(elephantMint)
                    .accessibilityHidden(true)
                Text(post.authorName).font(.subheadline.weight(.semibold))
                Spacer()
                Text(post.createdAt, style: .relative).font(.caption).foregroundStyle(.secondary)
            }
            Text(verbatim: post.body).font(.body).frame(maxWidth: .infinity, alignment: .leading)
            if !post.attachmentPaths.isEmpty {
                PostGallery(post: post, store: store)
                    .id(post.attachmentPaths)
            }
        }
    }
}

private struct PostGallery: View {
    let post: Post
    let store: any PostStore
    @State private var page = 0

    private var count: Int { post.attachmentPaths.count }

    var body: some View {
        if count == 1 {
            PostPhoto(post: post, store: store, index: 0).frame(height: 230)
        } else {
            TabView(selection: $page) {
                ForEach(0..<count, id: \.self) { index in
                    PostPhoto(post: post, store: store, index: index).tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 230)
            .overlay(alignment: .bottomTrailing) {
                Text("\(page + 1)/\(count)").font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .foregroundStyle(.white).background(.black.opacity(0.72), in: Capsule())
                    .padding(8).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

private struct PostPhoto: View {
    let post: Post
    let store: any PostStore
    let index: Int
    @State private var photo: UIImage?
    @State private var loading = true

    var body: some View {
        ZStack {
            Color(uiColor: .secondarySystemBackground)
            if let photo {
                Image(uiImage: photo).resizable().scaledToFit()
                    .accessibilityLabel("첨부 사진 \(index + 1)/\(post.attachmentPaths.count)")
            } else if loading {
                ProgressView().accessibilityLabel("사진 불러오는 중")
            } else {
                Label("사진을 불러오지 못했어요", systemImage: "photo")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task {
            guard loading else { return }
            let bytes = try? await store.image(for: post, at: index)
            guard !Task.isCancelled else { return }
            photo = bytes.flatMap(PickerPhoto.display)
            loading = false
        }
    }
}

private struct AreaSheet: View {
    let current: Area
    let select: (Area) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var suggestion = AreaSuggestion()

    var body: some View {
        NavigationStack {
            List {
                Section("직접 선택") {
                    ForEach(Area.allCases) { area in
                        Button {
                            select(area)
                        } label: {
                            HStack {
                                Text(area.name).foregroundStyle(elephantInk)
                                Spacer()
                                if current == area { Image(systemName: "checkmark").accessibilityLabel("선택됨") }
                            }
                        }
                    }
                }
                Section("선택 사항") {
                    Button {
                        suggestion.request()
                    } label: {
                        Label("현재 위치로 동네 추천", systemImage: "location")
                    }.disabled(suggestion.pending)
                    if suggestion.pending { ProgressView("동네 찾는 중") }
                    if let message = suggestion.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    if let area = suggestion.suggested { Button("\(area.name) 선택") { select(area) } }
                }
            }.navigationTitle("내 동네").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
        }.onDisappear { suggestion.cancel() }
    }
}

private struct ConnectionSheet: View {
    let isConnected: Bool
    let submit: (RemotePosts?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var invalid = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("HTTPS 서버 주소", text: $address).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("데모 토큰", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if invalid { Text("HTTPS 원본 주소와 데모 토큰을 확인해 주세요.").foregroundStyle(.red) }
                    Button("연결 설정") {
                        guard let store = RemotePosts(server: address, token: token) else { invalid = true; return }
                        token = ""
                        submit(store)
                    }
                } header: {
                    Text("테스트 서버")
                } footer: {
                    Text("신뢰하는 테스트 서버만 입력하세요. 주소와 토큰은 현재 실행 중에만 사용합니다.")
                }
                if isConnected { Button("연결 끊고 샘플 피드로 돌아가기") { submit(nil) } }
            }
            .navigationTitle("데모 연결").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } } }
        }
    }
}
