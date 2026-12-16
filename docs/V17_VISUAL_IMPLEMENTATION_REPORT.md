# V17 실제 화면 검토

아래 표는 리뷰 기준 커밋 `b1bdcf3`에서 격리 DB·합성 계정으로 확보한 Chromium 캡처 목록이다. 캡처는 저장소 루트의 `screenshots/local/socialing/`과 [PR #21의 App checks](https://github.com/mindangdang/find_friend/pull/21/checks)에서 내려받을 수 있는 `chromium-screenshots`에 저장한다. 검토 시에는 [캡처 코드](../frontend/tests/e2e/socialing.cjs)와 [매칭·Moment 캡처 코드](../frontend/tests/e2e/socialing-v15.cjs)의 화면 진입 조건을 함께 확인한다.

| 필수 화면 | 캡처 파일 |
| --- | --- |
| 서비스 시작 | `360-light-welcome.png`, `390-dark-welcome.png` |
| 친구 연결 | `360-light-v15-friend-onboarding.png` |
| 홈 신청 전 | `360-light-home-friend-connect.png`, `360-light-home-conditions.png` |
| 홈 매칭 대기 | `390-dark-home-waiting.png` |
| 홈 후보 도착 | `360-light-home-candidates.png` |
| 홈 약속 상태 | `360-light-home-appointment.png`, `360-light-home-appointment-detail.png` |
| 매칭 기본 조건 | `360-light-v15-basic-settings.png` |
| 고급 설정 | `360-light-v15-advanced-settings.png` |
| 후보 검토 | `360-light-v15-candidate-details.png`, `390-dark-v15-round-candidates.png` |
| 매칭 성공 | `390-dark-v16-assigned-date.png` |
| 채팅 목록 | `360-light-conversations.png` |
| 그룹 채팅 | `{360,390}-{light,dark}-free-group-chat.png`, `390-dark-v15-assigned-chat.png` |
| Moment 작성 | `390-dark-v16-moment-consent.png`, `390-dark-v16-moment-recovery.png` |
| Moment 상세 | `360-light-v16-moment-photo.png`, `1280-light-v16-moment-thread.png` |
| 공통 약속 상세 | `360-light-activity-recommendation.png` |
| 예치 / 체크인 | `390-dark-deposit.png`, `390-dark-checkin.png` |
| 만남 완료 | `360-light-after-visit.png`, `390-dark-followup.png` |
| 개인 관계 | `360-light-personal-relationship.png` |
| 프로필 | `{360,390}-{light,dark}-profile.png` |
| 공개 활동 | `360-light-public-program.png` |

## 검토와 제약

- 좁은 화면의 가로 넘침을 Chromium에서 검사한다. 합성 사진과 이니셜 표시, 사진 동의 철회, 실패한 업로드 재시도와 한 번 게시를 검증했다. 사진 하단의 블러 경계를 페이드로 완화했고 프로필 편집 버튼의 웹 렌더링을 수정했다. 실제 메시지를 보낸 라이트·다크 화면과 확인된 홈 약속, 기본 조건, 개인 관계 화면을 다시 검토했다.
- 제공된 문서에는 `media-generation-find-friend-profile-glass-subt-0-c2c822c6-8d0e-4e69-a1ef-40408300febe.webp`, `media-generation-find-friend-chat-glass-subtle-0-2aad8afc-0724-414c-ba12-5c970862a235.webp` 경로가 적혀 있다. 작업 환경에서 두 원본 파일을 찾을 수 없어 원본 나란히 비교는 보류했다. 명세의 텍스트·색상·조작부 규격을 적용했다.
- iOS와 Android의 번들 생성을 확인했다. 실제 기기의 키보드·사진 선택·GPS·스크린 리더와 접근성 설정은 별도 시험이 필요하다. 긴 이름·큰 글자·극단 휘도 사진의 화면 비교와 동작 줄이기·투명도 설정의 런타임 조합 검증은 미완료다.

[디자인 명세](VISUAL_DESIGN_SPEC.md) · [개발 및 검증 보고](V17.0_REPORT.md)

## 최종 수정의 시각 인수

프로필 이름은 화면 폭만으로 크기를 정하던 방식을 실측으로 바꿨다. 탭 선택점은 아이콘 아래에 두고 비선택 상태의 약한 색을 복원했다. 채팅 본문에서 소개 미션 버튼을 더보기로 이동했고 질문은 바로 답할 수 있는 버튼으로 줄였다. 검정·흰색 합성 배경 위 모든 글래스 텍스트와 조작부 대비를 기존 임곗값으로 검사했다.

중간 실행 `696b597`의 360px·390px 라이트/다크 프로필과 그룹 채팅, 긴 한국어 이름의 이니셜, 원장, Moment 비활성 작성과 업로드 복구를 검토했다. 만남 완료 캡처에서 GPS 인증과 수동 출석이 함께 표시되어 검증된 참석자에게 수동 조작을 숨겼다. 최종 캡처는 같은 PR의 최신 `chromium-screenshots`에서 제공한다. 이 아티팩트는 화면 폭·테마, 축소한 웹 뷰포트와 강제 색상/동작 줄이기 조합을 보여주는 자료다. [중간 Chromium 실행](https://github.com/mindangdang/find_friend/actions/runs/49733098572)

`cb143e9`의 GitHub Chromium 실행에서 캡처 48장을 확보했다. `360-light-home-visit-complete.png`와 `360-light-home-followup-planning.png`에서 완료와 새 조율의 주요 행동을 각각 확인했다. `360-light-archived-appointment-peers.png`에 예치 반환, 참석과 함께 만난 사람을 확인했고, `390-dark-moment-transition-retained-photo.png`에서 Moment 활성화 후에도 전환 전 사진을 읽었다. `360-light-chat-focused-high-contrast.png`에서 높이 540px로 줄인 웹 화면의 입력 포커스와 하단 표시를 확인했다. 실제 키보드와 플랫폼 접근성은 실기 검증 대상이다. [Chromium 캡처 48장](https://github.com/mindangdang/find_friend/actions/runs/49735775642/artifacts/16970741451)

지정된 승인 WebP 원본 두 개는 Cloud 작업 폴더와 제공 파일에 없었다. 원본 대조와 실제 iOS·Android 키보드, Safe Area, 글자 확대 및 스크린 리더 검증은 **BLOCKED**다. 최신 Chromium 캡처의 성공 범위는 [검증 보고](V17.0_REPORT.md)에 기록한다.
