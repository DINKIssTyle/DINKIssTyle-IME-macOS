# DKST 업데이트 배포 및 확인

## 사용자 동작

macOS 12 이상에서 설치된 DKST의 환경설정을 실행하면 그날 처음 한 번 정식판을 확인한다. 실패한 날에도 **정보 → 업데이트 확인…**으로 다시 시도할 수 있다. 날짜는 Mac의 현지 달력 기준이다. 자동 확인 시 오류와 최신 상태 알림은 생략한다. 입력기 프로세스에서는 네트워크 요청을 하지 않는다.

업데이트 창에 현재 버전, 새 버전, 변경 사항, 설치 중 종료 안내가 표시된다. **나중에**를 선택하면 다운로드하지 않는다. **업데이트 설치**를 누르면 [Sparkle의 PKG 설치](https://sparkle-project.org/documentation/package-updates/)가 다운로드, 검증, 인증과 설치를 처리한다. 시스템 인증창에서는 관리자의 승인이 필요하다.

macOS 10.15 및 11에서는 정보 탭에서 GitHub 릴리즈 페이지를 연다. 개발용으로 분리해 실행한 설정 앱도 수동 확인 시 릴리즈 페이지를 연다. 설치 앱 안에 포함된 설정 앱에서 자동 설치를 테스트한다.

## 최초 도입과 배포

기존 Sparkle 미포함 버전은 먼저 DMG 또는 PKG로 직접 업데이트해야 한다. 최초 저장소의 `appcast.xml`은 항목이 없는 서명된 목록이다. 이 파일과 업데이트 소스를 main에 반영해야 설정 앱의 고정 URL이 유효해진다. 이전에 배포한 버전과 같은 번호를 다시 사용하지 않는다.

1. `build.config`에서 표시 버전과 짧은 버전을 동일한 숫자 세 자리 형식으로 올린다. 빌드 번호는 그 버전과 같거나 뒤에 숫자 한 자리를 더 붙인 형식으로 올린다. 예를 들어 `2.8.8`과 `2.8.8.1`을 쓸 수 있다.
2. Developer ID Application 및 Installer 인증서, 공증 프로필과 Sparkle 서명 키를 사용할 수 있는 Mac에서 아래 명령을 실행한다. 기존 빌드 스크립트는 build 폴더를 다시 만든다. Sparkle 2.11.0 아카이브는 첫 빌드 시 다운로드하고 매번 SHA-256을 확인한다.

```sh
DKST_RELEASE_NOTES='이번 정식 버전의 변경 사항을 입력하세요.' ./build-pkg.sh --notarize
```

3. `dist/`의 공증된 `DKST-KOREAN-IME-Signed.dmg`와 `DKST-버전-macOS.pkg`를 동일한 GitHub 정식 릴리즈에 첨부한다. 태그는 소문자 v와 짧은 버전을 붙인다. 예전 signed 접미사 태그와 베타·RC 태그는 새 목록에 자동 등록되지 않는다.
4. GitHub 공개 후 `python3 Scripts/prepare-update.py`를 실행한다. 공개된 태그, 정식 여부, 각 파일의 URL 및 GitHub SHA-256을 로컬 산출물과 대조하고 서명된 목록을 저장소 루트로 복사한다. 검증에 실패하면 기존 목록을 유지한다.
5. 루트 `appcast.xml`만 검토해 main에 반영한다. 서명 후에는 줄바꿈을 포함해 XML을 직접 수정하지 않는다. [실제 피드](https://raw.githubusercontent.com/DINKIssTyle/DINKIssTyle-IME-macOS/main/appcast.xml)가 갱신된 뒤 이전 버전에서 확인한다.

Sparkle 서명 계정은 `com.dinkisstyle.inputmethod.DKST`다. 개인 키는 배포 Mac의 로그인 키체인에 보관한다. 교체나 Mac 이전 전 안전한 별도 백업을 준비한다. 공개키는 `Scripts/sparkle.sh`에 있다. [서명된 피드](https://sparkle-project.org/documentation/#signing-feeds)와 번들 ID 확인을 강제하므로 다른 키로 서명한 목록은 기존 앱이 거부한다. 팀 ID 변경 시 패키지, 설치 스크립트, 설정 앱의 서명 정책을 함께 검토한다.

## 설치 및 복구 검증

- PKG는 전용 준비 폴더에 앱을 풀고 서명과 기존 버전을 검사한다. 다른 로그인 세션이 사용 중이거나 종료 요청 후 10초가 지나도 앱이 실행 중이면 교체를 중단한다. 교체 직후 서명 검증에 실패하면 기존 앱을 복원한다. 직전 시스템 앱은 `/private/var/db/com.dinkisstyle.inputmethod.DKST/rollback/DKST.app`에 남긴다.
- 사용자 설치본이 있으면 **이전 및 업데이트 설치**에 동의한 뒤 `~/Library/Application Support/DKST/Backups/` 아래에 복사한다. 시스템 설치와 서명, 기존 사본의 일치를 확인한 뒤 사용자 설치본만 휴지통으로 옮긴다. 기존 설정과 사전은 건드리지 않는다.
- 환경설정 재실행 시 입력 소스를 등록하고 활성화한다. 이전에 DKST를 선택한 경우에만 다시 선택한다. 등록 실패 시 로그아웃 후 로그인 안내를 표시한다.
- 실제 배포 전에 별도 Mac에서 공증된 두 빌드로 관리자 인증 취소, 다운로드 취소, 네트워크 오류, 재실행, 사용자 설치본 이전, 한글 첫 음절 입력을 검사한다. 로컬 모의 검사만으로 이 단계의 성공을 보장할 수 없다.

```sh
bash Sources_Tester/run-tests.sh
DKST_TEST_MODE=debug bash Sources_Tester/run-tests.sh
python3 Sources_Tester/PackageInstallTests.py build/DKST.app
```

마지막 명령은 해당 팀의 Developer ID로 서명한 앱을 사용하며 임시 폴더와 모의 프로세스 검사로 교체 및 복구를 시험한다.
