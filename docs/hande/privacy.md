# 한데(Hande) 개인정보처리방침

> 이 문서는 Android(Google Play)·iOS(App Store) 「한데」 앱이 **앱 안에서** 여는 페이지이며, Google Play Console 「개인정보처리방침 URL」·App Store Connect 「Privacy Policy URL」 에 같은 주소를 적는다. 게시 주소: `https://jinwon-int.github.io/family-messenger/hande/privacy/`

- 앱 이름: **한데**(Hande) — Android `com.seoyoon_family.hande` · iOS `com.seoyoon-family.hande`
- 개발·운영 주체(개인정보처리자): **rnmaru.com 을 운영하는 법인**(Apple Developer Program·Google Play 개발자 계정의 조직 명의와 동일. 법인명·주소는 스토어 등록 명의와 같게 기입: 주식회사 진원인터내셔널)
- 문의·요청 연락처: **support@rnmaru.com**
- 시행일(최종 수정일): **2026-12-28**
  - 이번 개정(2026-12-28 시행): iOS 의 사진 보관함 접근(2-3 권한)에 **동영상**을 더했다 — 「사진·동영상 보내기」에서 보낼 동영상도 고를 수 있고, 보내기 전에 기기 안에서 크기를 줄이고 위치 정보를 뺀다. 이 기능이 든 iOS 앱 버전부터 적용된다.
  - 직전 개정(2026-12-21 시행): 4절을 처리 위탁(4-1)·제3자 제공(4-2)·국외 이전(4-3)·이용자가 기기에서 직접 쓰는 외부 서비스(4-4)로 나누고, Google(Firebase Cloud Messaging)·Apple(APNs)·Cloudflare 의 국외 이전 사항(이전받는 자·국가·항목·일시와 방법·목적·기간·거부 방법)을 적었다. Android 에서 알림을 거절하거나 끈 기기는 FCM 에 등록하지 않는다 — 이 동작이 든 앱 버전부터 적용된다.
  - 그 전 개정(2026-12-17 시행): **Android 새 메시지 알림**을 더했다 — 2-1 「푸시 토큰」, 2-2, 2-3 권한, 4절 Google(Firebase Cloud Messaging). Android 알림은 이 기능이 든 앱 버전부터 적용되고, 그 전 버전은 알림이 없다. 같은 개정에서 **iOS 「사진 보내기」의 사진 보관함 접근**(2-3 권한)을 더했다 — 이 기능이 든 iOS 앱 버전부터 적용된다.
- 적용 범위: 한데 Android·iOS 앱과, 위 운영 주체가 운영하는 한데 릴레이 서버(`relay.seoyoon-family.com`)·한데 웹(`hande.seoyoon-family.com`)

## 0. 먼저 알아 둘 것 — 서버는 운영자마다 다르다
한데 앱은 **서버 주소(도메인)를 사용자가 고르는 구조**다(첫 화면 「서버 찾기」). 이 방침은 위 운영 주체가 운영하는 서버에 대한 설명이며, **다른 운영자가 자기 서버를 돌리면 그 운영자의 방침이 적용된다**(앱은 그 서버로 암호문·메타데이터를 보낸다). 앱 자체는 운영 주체에게 아무것도 따로 보내지 않는다 — 앱이 통신하는 상대는 사용자가 고른 서버 하나뿐이다.

## 1. 한데는 무엇인가
가족끼리 쓰는 **종단간 암호화(E2EE, IETF MLS RFC 9420)** 메신저다. 대화 내용과 첨부는 보내는 기기에서 암호화되어 받는 기기에서만 풀린다. 서버(릴레이)는 암호문을 전달·보관할 뿐 **열 수 없다**. 가입은 공개되어 있지 않다 — 서버 운영자가 허용한 Google 계정으로만 로그인한다(Cloudflare Access).

## 2. 수집·저장하는 정보
### 2-1. 서버(릴레이)에 저장되는 것
릴레이의 저장소(SQLite `native-mls-v2.db` + 기기 정책 체인 파일)에 실제로 있는 항목 전부다(소스: `archive/native-mls/server/store.go` 스키마).

| 항목 | 내용 | 왜 | 보관 |
|---|---|---|---|
| 로그인 신원(계정 식별자) | 운영자가 허용한 Google 계정으로 Cloudflare Access 에 로그인한 결과의 **신원 식별자(`subject`, 이메일 형식)** | 기기 등록 기록과 요청을 같은 사람에게 묶기 위해 | 기기 기록이 있는 동안. 폐기 뒤에도 체인에 「폐기됨」 상태로 남는다(불변 기록, 6절) |
| 기기 기록(기기 정책 체인) | 앱이 만든 **기기 ID**(`<이름>-android-<난수>` / `<이름>-iphone-<난수>`), 사용자 이름(`actor`, 운영자가 정한 영문 이름 — 실명일 수 있음), 서명 **공개키**, 지문(공개키 해시), 상태(활성/폐기), 역할(등록 기기), 승인 서명 | 어느 기기가 가족 구성원의 것인지 확인하고 메시지 발신자를 검증 | **불변 기록**(폐기해도 「폐기됨」으로 남음) |
| 새 기기 등록 요청(후보 우편함) | 새 기기의 기기 ID·이름·`subject`·서명 공개키·지문 | 같은 사람의 다른 기기가 지문을 비교해 승인하도록 | **10분** 뒤 자동 삭제(승인되면 즉시 삭제) |
| 대화방 메타데이터 | 대화방 이름(사용자가 지음, 평문), 만든 기기, 참여 기기 목록(기기 ID·이름), MLS epoch/순번, 생성·종료 시각 | 메시지 전달 순서·멤버십 관리 | 대화방이 있는 동안(운영자가 삭제할 때까지) |
| 읽기 커서 · 읽음 위치 | 기기별 읽기 커서(순번), 사람별 **읽음 위치**(순번·시각) | 보관 정리 기준·안 읽음 표시를 기기 간에 공유 | 멤버인 동안(+ 제거 후 7일 유예) / 대화방이 있는 동안 |
| 메시지·첨부 **암호문** | MLS 로 암호화된 메시지 바이트(열 수 없음)와 그 메타데이터: 발신 기기 ID, 순번, 종류(commit/welcome/application), 시각, 해시. 첨부도 암호화된 바이트(크기·발신 기기·시각만 평문)로 보관되며 파일 키는 암호화된 메시지 안에만 있다 | 다른 기기에 전달 | 일반 메시지: 모든 참여 기기가 받아간 뒤 정리, **최대 30일**. 첨부: **최대 60일**. 그룹 키 갱신 기록(commit/welcome): 최근 8 epoch(안전 상한 256 epoch) |
| 키 패키지(공개) | 기기가 초대받기 위해 올려 두는 MLS **공개** 키 패키지 | 새 대화방 초대 | 대화방용 7일 · 로비용 30일(또는 사용 즉시) |
| 푸시 토큰 | iOS 앱의 APNs 기기 토큰 또는 Android 앱의 FCM 등록 토큰, 그리고 앱 식별자 | 새 메시지 알림 — 서버가 보내는 것은 「어느 대화방에 몇 번째 글이 왔다」(대화방 ID·순번)뿐이고 내용·보낸 사람은 싣지 않는다 | 기기가 등록을 거둘 때(Android 「이 기기 지우기」·「서버 바꾸기」·앱 삭제 뒤 운영자 폐기)까지. Apple·Google 이 토큰이 더는 유효하지 않다고 답하면 서버가 바로 지운다 |
| 서버 로그 | 요청 경로·상태·기기 ID·오류(토큰·메시지 내용 없음) | 장애 대응 | 최대 **30일**, 단 저널 용량 상한(1 GB)에 걸리면 그보다 짧게 자동 삭제(2026-10-29 실측: 약 3일 분) |
| 오프호스트 백업(스냅샷) | 위 저장소의 사본(암호문·메타데이터·정책 체인) | 서버 장애 복구 | 최근 6시간 전량 + 하루 1개 × **30일**(#589) — 삭제된 데이터가 백업에는 최대 30일 더 남을 수 있다 |

**이메일 주소**는 위 `subject` 로만 서버에 들어온다(Google 로그인 결과). 전화번호·주소·생년월일 등은 받지 않는다.

Cloudflare Access(로그인 창)는 Google 계정 이메일·로그인 시각을 **Cloudflare 의 Access 로그**에 남긴다(Cloudflare 개인정보처리방침 적용). 한데 서버는 그 로그에 접근하지 않는다.

### 2-2. 이 기기(앱 안)에만 저장되는 것
- 복호화된 대화 기록(`messages.db`), MLS 그룹 상태·서명 비밀키(Android Keystore / iOS Secure Enclave·Data Protection 으로 봉인), 로그인 세션 값(봉인), 설정(서버 주소·이름·읽음 위치·알림 권한을 물었는지), Android 는 서버에 올린 알림 등록의 지문(토큰 원문이 아닌 해시)과 시각. 앱 전용 저장소이며 **OS 백업·기기 이전에서 제외**된다. 앱을 삭제하거나 설정의 「이 기기 지우기」를 누르면 지워진다.

### 2-3. 수집하지 않는 것
- **메시지·첨부 내용**: 운영자도 볼 수 없다(종단간 암호화). 서버에는 암호문만 있다.
- **분석(애널리틱스)·크래시 리포팅·광고 SDK 없음**, 광고 식별자 없음, 추적(트래킹) 없음, 제3자 데이터 판매·공유 없음. Android 는 알림 전달에만 Google 의 Firebase Cloud Messaging 을 쓴다(4절) — Google 애널리틱스는 넣지 않았고, 전달 통계 내보내기도 켜지 않았다.
- **알림에 실리는 내용**: 서버와 Apple·Google 을 거치는 알림 신호에는 대화 내용이 없다. Android 는 신호를 받은 기기가 그 글을 직접 받아 복호화한 뒤 **기기 안에서** 알림을 만든다(보낸 사람과 본문은 기기 밖으로 다시 나가지 않는다).
- **연락처·마이크 접근 없음.** 첨부는 사용자가 고른 사진·동영상·파일만 암호화해 전송한다. Android 앱 권한은 인터넷과 **알림**(선택 — Android 13 이상에서 한 번 묻고, 거절해도 앱은 그대로 쓸 수 있다. 알림 권한을 거절하거나 기기 설정에서 한데 알림을 끄면 알림 전달을 위한 FCM 등록(4-3)도 하지 않는다)이며, 알림 전달 라이브러리(Firebase Cloud Messaging)가 기기를 깨우고 네트워크 상태를 보는 권한을 함께 쓴다. iOS 는 알림 권한(선택), 「사진·동영상 보내기」에서 보낼 사진과 동영상을 고를 때 **사진 보관함 접근** 권한(선택 — 전체 또는 「선택한 사진만」 허용할 수 있고, 거절해도 시스템 사진 선택 창으로 보낼 수 있다. 보관함의 사진과 동영상은 기기 안의 선택 화면에만 보이고, 고른 것만 그 대화에 암호화해 보낸다. 동영상은 보내기 전에 기기 안에서 크기를 줄이고 위치 정보를 뺀다 — 운영자 서버로 목록을 보내거나 저장하지 않는다), 받은 사진을 사진 앱에 저장할 때 **사진 추가** 권한(선택), 단축어·Siri 「목적지 찾기」를 쓸 때만 「앱을 사용하는 동안」 **위치**(선택)를 묻는다.
- **「말로 입력」(iOS)**: 말소리는 **Siri**(Apple)가 받아쓰고, 한데 앱은 받아쓴 글만 받아 지금 열린 대화방(없으면 마지막으로 연 방)의 **입력칸에 넣기만** 한다. 앱은 마이크를 쓰지 않고, 보내기 전까지 글은 이 기기의 작성 중 초안에만 있다(운영자 서버로 보내지 않는다). Siri 처리는 Apple의 개인정보 처리방침을 따른다.
- **「목적지 찾기」(iOS)**: 입력하거나 말한 목적지 이름과 검색 범위(위치를 허용하면 현재 위치 주변, 허용하지 않으면 대한민국 전체)는 장소 후보를 찾기 위해 기기에서 **Apple 지도 검색**으로 바로 보내고, 고른 장소의 이름·좌표는 길안내를 위해 기기의 **티맵 앱**으로 넘긴다. 운영자 서버로 보내지 않고 앱에 저장하지도 않는다. 그 뒤의 처리는 Apple·티맵모빌리티 정책을 따른다.
- 연령·성별·결제 정보를 받지 않는다. 유료 기능·인앱 결제 없음.

## 3. 이용 목적
가족 메신저 기능 제공(기기 등록·메시지 전달·알림)과 장애 대응. 그 밖의 목적(마케팅·프로파일링·판매·AI 학습)으로 쓰지 않는다.

## 4. 처리 위탁·제3자 제공·국외 이전
### 4-1. 처리 위탁
운영 주체는 서비스 제공을 위해 다음 업무를 위탁한다(개인정보 보호법 제26조).

| 수탁자 | 위탁 업무 | 처리하는 정보 |
|---|---|---|
| Cloudflare, Inc. | 서버 앞단 네트워크 전달(터널·TLS), 로그인 보호(Access) | 경유 트래픽(암호문·메타데이터), Access 로그인(Google 계정 이메일·로그인 시각) |
| Google LLC | Android 새 메시지 알림 전달(Firebase Cloud Messaging) | 4-3 표의 항목 |
| Apple Inc. | iOS 새 메시지 알림 전달(APNs) | APNs 토큰, 알림 신호(대화방 ID·순번 — 내용 없음) |

### 4-2. 제3자 제공
운영 주체는 이용자의 개인정보를 제3자에게 제공하지 않는다. 법령에 따른 요구가 있어도 서버에는 암호문과 2-1 의 메타데이터만 있다.

### 4-3. 국외 이전
4-1 의 위탁에 따라 다음과 같이 개인정보가 국외로 이전된다(개인정보 보호법 제28조의8 제1항 제3호).

| 구분 | Google LLC (Firebase Cloud Messaging) |
|---|---|
| 이전받는 자·연락처 | Google LLC — 개인정보 문의는 Firebase 지원 창구([Privacy and Security in Firebase](https://firebase.google.com/support/privacy) 안내) |
| 이전 국가 | 미국 등 Google 또는 그 대리인이 시설을 운영하는 국가(Firebase 는 그 어느 곳에서든 처리·저장할 수 있다고 밝힌다) |
| 이전 항목 | Firebase 설치 ID, FCM 등록 토큰, 앱 식별자·앱 버전, IP 주소 등 서비스 이용 정보, 알림 신호(대화방 ID·순번 — 내용·보낸 사람 없음) |
| 이전 일시·방법 | 알림이 켜진 기기가 등록을 마칠 때 기기에서 Google 서버로, 새 글이 올 때마다 운영 서버에서 Google 서버로 암호화된 통신(TLS)으로 전송 |
| 이용 목적 | 새 메시지 알림 전달 |
| 보유·이용 기간 | 알림 신호: 전달 즉시, 기기가 꺼져 있으면 늦어도 1일 뒤 폐기. FCM 등록 토큰: 앱이 지울 때(알림 끄기·「이 기기 지우기」)까지. Firebase 설치 ID: 앱이 삭제를 요청할 때(알림 끄기·「이 기기 지우기」)까지이며, 요청 후 180일 이내 Google 의 운영·백업 시스템에서 삭제 |
| 거부 방법·절차·효과 | 알림 권한을 거절하거나 기기 설정에서 한데 알림을 끄면 FCM 에 등록하지 않으며 이전도 일어나지 않는다. 이미 등록된 기기는 알림을 끄면 앱이 서버 등록·FCM 토큰·Firebase 설치 ID 를 지운다. 이 경우 새 메시지 알림을 받을 수 없고, 앱의 다른 기능은 그대로 쓸 수 있다 |

| 구분 | Apple Inc. (Apple Push Notification service) |
|---|---|
| 이전받는 자·연락처 | Apple Inc. — 개인정보 문의는 Apple 개인정보 문의 양식([apple.com/legal/privacy/contact](https://www.apple.com/legal/privacy/contact/)) |
| 이전 국가 | 미국(Apple 은 전 세계에서 수집한 개인정보를 일반적으로 미국의 Apple Inc. 에 저장한다고 밝힌다) |
| 이전 항목 | APNs 기기 토큰, 앱 식별자(Bundle ID), 알림 신호(대화방 ID·순번 — 내용·보낸 사람 없음) |
| 이전 일시·방법 | 새 글이 올 때마다 운영 서버에서 Apple 서버로 암호화된 통신(TLS)으로 전송 |
| 이용 목적 | iOS 새 메시지 알림 전달 |
| 보유·이용 기간 | 알림 신호: 전달 즉시, 기기가 꺼져 있으면 Apple 의 저장 정책에 따라 최대 30일 보관 뒤 폐기(기기마다 마지막 1건만 보관). APNs 기기 토큰: Apple 개인정보처리방침에 따라 목적 달성에 필요한 기간 |
| 거부 방법·절차·효과 | 알림 권한을 허용하지 않으면 앱이 APNs 에 등록하지 않으며 이전도 일어나지 않는다. 로그아웃하면 서버 등록을 지운다. 이 경우 새 메시지 알림을 받을 수 없고, 앱의 다른 기능은 그대로 쓸 수 있다 |

| 구분 | Cloudflare, Inc. (네트워크 전달·로그인 보호) |
|---|---|
| 이전받는 자·연락처 | Cloudflare, Inc. — privacyquestions@cloudflare.com |
| 이전 국가 | 주로 미국·유럽경제지역(EEA)에 저장하며, Cloudflare 그룹이 운영하는 다른 국가에서 접근·처리할 수 있다고 밝힌다 |
| 이전 항목 | 경유 트래픽(암호문·요청 메타데이터·접속 IP 주소), Access 로그인 기록(Google 계정 이메일·로그인 시각) |
| 이전 일시·방법 | 앱이 서버에 접속할 때마다, 그리고 로그인할 때 기기에서 Cloudflare 네트워크로 암호화된 통신(TLS)으로 전송 |
| 이용 목적 | 서버 앞단 네트워크 전달, 허용된 계정만 들어오도록 로그인 보호 |
| 보유·이용 기간 | Access 로그인 기록: 운영자가 쓰는 Cloudflare Zero Trust 요금제의 로그 보관 기간(무료 24시간, Standard 30일, Enterprise 180일). 경유 트래픽: Cloudflare 개인정보처리방침에 따라 사업 목적에 필요한 기간 |
| 거부 방법·절차·효과 | 서버 접속과 로그인이 모두 Cloudflare 를 거치므로 이 이전만 따로 거부할 수는 없다. 거부하려면 서비스 이용을 그만두고 [계정 및 데이터 삭제 안내](delete-account.md) 의 절차로 로그인 허용 해제를 요청한다 |

릴레이 서버의 위치는 운영자 문서(Family Wiki)에 적는다.

### 4-4. 이용자가 기기에서 직접 쓰는 외부 서비스
아래는 운영 주체를 거치지 않고 이용자의 기기에서 바로 쓰는 서비스이며 각 사 정책을 따른다.

| 상대 | 무엇을 | 왜 |
|---|---|---|
| Google LLC | Google 계정 로그인(Cloudflare Access 의 신원 제공자) | 로그인 신원 확인 |
| Apple Inc. (Siri·지도 검색) | iOS 「말로 입력」의 말소리, 「목적지 찾기」의 목적지 이름·검색 범위 | 받아쓰기·장소 후보 찾기 |
| 티맵모빌리티(티맵 앱) | 고른 장소의 이름·좌표 — 기기 안에서 티맵 앱으로 넘김 | 길안내 |

## 5. 보안
전송 구간 TLS, 메시지 종단간 암호화(MLS — 표준 알고리즘: X25519·AES-128-GCM·SHA-256·Ed25519), 기기 비밀키는 기기의 보안 하드웨어(Android Keystore StrongBox/TEE · iOS Secure Enclave/Data Protection)로 보호. 새 기기는 이미 쓰는 내 기기의 지문 비교 승인 또는 운영자의 대역외 승인으로만 등록된다. 서버는 폐기된 기기의 요청을 모두 거부한다.

## 6. 보관·삭제 — 이용자의 권리
- **이 기기의 자료 삭제**: 앱 설정 → 「이 기기 지우기」(즉시, 되돌릴 수 없음). 앱 삭제도 같은 효과다.
- **서버의 기기 기록 폐기·대화방 데이터 삭제·로그인 허용 해제**: [계정 및 데이터 삭제 안내](delete-account.md) 의 절차로 운영자에게 요청 — 접수 후 **7일 이내** 처리하고 회신한다. 기기 정책 체인은 변조 방지용 불변 기록이라 폐기된 기기의 **기기 ID·공개키·지문·`subject`** 는 「폐기됨」 상태로 남으며(그 외 용도 없음), 그 기기로는 어떤 요청도 할 수 없다. 암호문은 2-1 의 보관 기간이 지나면 자동 삭제되고, 백업에는 최대 30일 더 남을 수 있다.
- **열람·정정**: 서버에 사람이 읽을 수 있는 개인정보는 로그인 신원과 기기 기록뿐이며 연락처로 요청하면 제공·정정한다.
- 요청은 support@rnmaru.com 으로 보낸다(본인 확인: 로그인에 쓴 Google 계정에서 보낸 메일, 또는 가족 운영자가 직접 확인).

## 7. 아동
가족 구성원인 미성년자가 보호자(운영자)의 허용 아래 쓸 수 있다. 앱은 연령 정보를 수집하지 않으며 광고·외부 콘텐츠가 없다. 만 14세 미만(또는 거주국 기준 연령 미만) 아동의 계정은 보호자가 운영자로서 직접 허용·등록한다.

## 8. 변경
방침을 바꾸면 이 페이지에 시행일과 함께 게시한다(변경 이력은 이 저장소의 커밋 기록). 중요한 변경은 앱 알림 또는 가족 운영자가 직접 알린다.

---

## English summary
**Hande** (Android `com.seoyoon_family.hande`, iOS `com.seoyoon-family.hande`) is a family messenger with end-to-end encryption (IETF MLS). Developer/operator: the company operating **rnmaru.com**; contact **support@rnmaru.com**. Last updated 2026-12-17 (adds Android new-message notifications via Firebase Cloud Messaging, and on iOS optional Photos access for picking photos to send).

- The app talks only to the server you choose on the first screen. This policy covers the server operated by us (`relay.seoyoon-family.com`); another operator's server is covered by that operator's policy.
- **Stored on our server:** your login identity (the Cloudflare Access subject, an email address), a device record (app-generated device ID, your display name, public signing key, fingerprint, active/revoked state), pending device-approval requests (deleted after 10 minutes), room metadata (room name, members, sequence numbers, timestamps), read cursors/read positions, **ciphertext** of messages and attachments plus their metadata (sender device, sequence, time, hash), public MLS key packages, push tokens (iOS APNs device token or Android FCM registration token), and request logs (path, status, device ID; no content, no tokens).
- **Retention:** message ciphertext up to 30 days (attachments 60 days) after all members fetched it; key packages 7/30 days; approval requests 10 minutes; logs 30 days; off-host backups up to 30 days. The device-policy chain is append-only: a revoked device stays as a tombstone (device ID, public key, fingerprint, subject).
- **Not collected:** message or attachment plaintext (end-to-end encrypted; the operator cannot read it), analytics, crash reports, advertising identifiers, tracking, location, contacts, photos, microphone, age, payment data. On iOS the app may ask for Photos access when you pick photos to send (full or "selected photos only"; if you decline, the system photo picker still works). Your library is shown only on your device in the picker, and only the photos you choose are sent, end-to-end encrypted, to that conversation; the library is never uploaded to or stored by us. The app may also ask for add-only Photos access to save a received photo. The iOS Siri/Shortcuts 「목적지 찾기」 action sends the place name you enter or say, and a search area (around your current location if you allow location while the app is in use, otherwise South Korea), from your device directly to Apple Maps search, then hands the chosen place's name and coordinates to the TMAP app on your device; none of it is sent to or stored by us.
- **Notifications:** the wake-up signal sent through Apple or Google carries only a room ID and a sequence number — never message content or the sender. On Android the device then fetches and decrypts the message itself and builds the notification locally. The Android app asks for the notification permission once (Android 13+; optional). If you decline it or turn off Hande notifications in system settings, the app does not register with Firebase Cloud Messaging and nothing is sent to Google for notifications; turning notifications off later deletes the server registration, the FCM token and the Firebase installation ID.
- **Processors and overseas transfer:** Cloudflare, Google (FCM) and Apple (APNs) process data for us; for FCM the data may be processed in the United States or any country where Google maintains facilities; Apple generally stores data in the United States (APNs may hold an undelivered wake-up signal for up to 30 days); Cloudflare stores data mainly in the United States and the EEA. Firebase installation IDs are deleted from Google's systems within 180 days after the app asks for deletion.
- **Third parties:** Cloudflare (edge transport, Access login logs), Google (identity provider for the login; Firebase Cloud Messaging for Android notifications — Firebase installation ID, FCM registration token, app ID and version, service usage data such as IP address, and the room-ID/sequence wake-up signal, held for at most one day if the device is offline), Apple (APNs, no content; Maps search for 「목적지 찾기」), TMAP Mobility (the TMAP app, for navigation to the place you chose).
- **Your rights:** wipe this device in-app (Settings → "Wipe this device"); ask us at support@rnmaru.com to revoke a device, delete room data, or remove your login — handled within 7 days. See the [account and data deletion page](delete-account.md).
