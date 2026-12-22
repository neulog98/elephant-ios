# Elephant iOS · 동네 한 줄

## 구현 기술

- Swift · SwiftUI · iOS 16.4+ · Xcode
- Swift Concurrency(`async/await`, actor) · URLSession · Codable
- CoreLocation · PhotosUI · CoreTransferable · ImageIO
- Swift Package Manager(`ElephantCore`) · XCTest

## 구현 아키텍처

- **화면:** `ElephantApp`에서 `NeighborhoodView`를 시작합니다. `NeighborhoodView`가 권역·피드·초안을 관리하고, `Composer`가 전달받은 초안과 데이터 소스를 사용해 게시를 처리합니다.
- **데이터:** Swift Package인 `ElephantCore`에 공통 모델과 `PostStore` 프로토콜이 있습니다. 기본은 actor 기반 인메모리 `DemoPosts`이고, 데모 연결 시 URLSession 기반 `RemotePosts`를 사용합니다. 서버 연동 클라이언트는 구현됐지만 실제 서버 배포나 연동 검증을 뜻하지 않습니다.
- **기기 입력:** `AreaSuggestion`은 사용자가 요청할 때만 위치로 권역을 추천합니다. `PickerPhoto`는 최대 3장의 사진을 긴 변 1,600px 이하, 한 장당 2 MiB 이하의 JPEG로 메타데이터 없이 다시 인코딩합니다. 글쓰기에서 순서를 바꾸거나 삭제할 수 있고, 피드에서는 좌우로 넘겨 봅니다. 새 응답의 `image_paths`를 순서대로 사용하고, 배열이 없으면 기존 `image_path`를 읽습니다.

## 클래스 다이어그램

```mermaid
classDiagram
    class PostStore {
        <<interface>>
        +feed(area)
        +publish(area, body, images)
        +image(post, index)
    }
    class NeighborhoodView {
        <<struct>>
    }
    class Composer {
        <<struct>>
    }
    class DemoPosts {
        <<actor>>
    }
    class RemotePosts {
        <<struct>>
    }
    ElephantApp --> NeighborhoodView : 시작 화면
    NeighborhoodView --> Composer : 글쓰기
    NeighborhoodView --> AreaSheet : 권역 선택
    AreaSheet --> AreaSuggestion : 위치 추천
    NeighborhoodView --> PostStore : 피드 조회
    Composer --> PostStore : 글 등록
    NeighborhoodView --> PostGallery : 사진 페이지
    PostGallery --> PostStore : 사진 조회
    Composer ..> PickerPhoto : JPEG 변환
    DemoPosts ..|> PostStore
    RemotePosts ..|> PostStore
    RemotePosts --> APIOrigin : URL 구성 및 검증
    PostStore ..> Post : 반환 모델
    Post --> Area : 게시 권역
```
