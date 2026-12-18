# Elephant iOS · 동네 한 줄

SwiftUI로 만든 iOS 16.4+ 비공개 데모입니다. 신림권·봉천권의 최신 글을 읽고, 글과 선택 사진 한 장을 올립니다.

## 실행

1. Xcode에서 `Elephant.xcodeproj`를 열고 `Elephant` 스킴으로 iPhone 시뮬레이터를 실행합니다. 샘플 피드는 서버나 토큰 없이 동작합니다.
2. 서버 준비 후 상단 **데모**에서 신뢰하는 테스트 서버의 HTTPS 원본 주소와 데모 토큰을 입력합니다. 샘플 글과 서버 글은 섞이지 않습니다. 연결 정보·샘플 글·초안·선택 동네는 현재 실행 중에만 유지됩니다.
3. 연동 확인: Android에서 테스트 권역에 글을 작성한 뒤 iOS의 같은 권역을 새로고침합니다. 다른 권역에서는 보이지 않아야 합니다. 사진 한 장도 같은 방식으로 확인합니다.

```sh
swift test
xcodebuild -project Elephant.xcodeproj -scheme Elephant \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## 보안과 범위

- 위치는 사용자가 눌렀을 때 기기에서만 한 번 사용하는 동네 추천입니다. 위치 권한을 거부해도 직접 선택할 수 있고 좌표·주소를 전송하지 않습니다.
- 시스템 사진 선택기를 사용합니다. 긴 변 1,600px 이하, 2 MiB 이하의 JPEG로 다시 인코딩하며 원본 메타데이터와 파일명은 전송하지 않습니다.
- 사용자 입력 토큰은 메모리에만 둡니다. 상대 이미지 경로는 정확히 같은 HTTPS API의 해당 글 경로일 때만 요청합니다. 리디렉션을 따르지 않습니다. 게시 확인이 안 되면 자동으로 다시 보내지 않습니다.
- 토큰·서명키·프로비저닝 프로필·개인 설정을 커밋하지 않습니다. [시크릿 관리 가이드](https://github.com/neulog98/elephant-secret/blob/main/SECRET-HANDLING.md)와 [공통 API](https://github.com/neulog98/elephant-wiki/blob/main/docs/common-api.md)를 참고하세요.
- 앱 배포용 아이콘·프로덕션 서명·서버 운영은 이 데모 범위에 포함되지 않습니다.
