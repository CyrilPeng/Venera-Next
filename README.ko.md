<div align="center">
  <a href="README.md">简体中文</a> | <a href="README.en.md">English</a> | <a href="README.de.md">Deutsch</a> | <a href="README.ja.md">日本語</a> | <strong>한국어</strong>

  <br>
  <img src="assets/readme_logo.png" alt="VeneraNext" width="200" />

  # VeneraNext

  ![Flutter](https://img.shields.io/badge/Flutter-3.41.4-02569B?logo=flutter&logoColor=white&style=flat-square)
  [![Release](https://img.shields.io/github/v/release/CyrilPeng/venera-next?label=Release&color=10B981&style=flat-square)](https://github.com/CyrilPeng/venera-next/releases/latest)
  ![License](https://img.shields.io/badge/License-GPL--3.0-10B981?style=flat-square)
  <br>
  [![Downloads](https://img.shields.io/github/downloads/CyrilPeng/venera-next/total?style=flat-square&color=2ea44f&logo=github)](https://tooomm.github.io/github-release-stats/?user=CyrilPeng&repo=venera-next)
  [![Afdian](https://img.shields.io/badge/Afdian-Sponsor-ff69b4?style=flat-square)](https://ifdian.net/a/cyril/plan)

  <a href="https://trendshift.io/repositories/140830?utm_source=repository-badge&amp;utm_medium=badge&amp;utm_campaign=badge-repository-140830" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/repositories/140830" alt="Trendshift의 VeneraNext 저장소 배지" width="250" height="55" /></a>
  <a href="https://trendshift.io/repositories/140830?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-140830" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/140830/daily?language=Dart" alt="Trendshift의 VeneraNext 일일 Dart 순위" width="250" height="55" /></a>

</div>

<!-- featured-sponsors:start -->
<!-- featured-sponsors:end -->

---

<details>
<summary>목차</summary>

- [1. 프로젝트 소개](#introduction)
- [2. 주요 기능](#highlights)
- [3. 다운로드 및 설치](#download-and-installation)
  - [3.1 Android 휴대폰 및 태블릿](#android-phones-and-tablets)
  - [3.2 Android TV](#android-tv)
  - [3.3 Windows](#windows)
  - [3.4 HarmonyOS](#harmonyos)
  - [3.5 Linux](#linux)
  - [3.6 iOS](#ios)
  - [3.7 macOS](#macos)
- [4. 빠른 시작](#quick-start)
- [5. 사용 방법](#usage-guide)
- [6. 만화 소스 개발](#developing-comic-sources)
- [7. 자주 묻는 질문](#faq)
- [8. 개발자 자료](#developer-resources)
- [9. GitHub 스타 추이](#star-history)
- [10. 프로젝트 운영 범위](#statement)
- [11. 후원](#sponsors)
- [12. 감사의 말](#acknowledgements)
- [13. 라이선스](#license)

</details>

<a id="introduction"></a>
## 1. 프로젝트 소개

[VeneraNext](https://github.com/CyrilPeng/venera-next)는 [Venera](https://github.com/venera-app/venera)를 기반으로 개발을 이어 가는 Flutter 만화 뷰어입니다. **Android, Android TV, Windows, Linux, iOS, macOS, HarmonyOS**에서 사용할 수 있습니다.

> [!WARNING]
> **`veneranext.click`은 VeneraNext 프로젝트와 무관합니다. 해당 사이트나 출처가 불분명한 곳에서 설치 파일을 받지 마세요.**
>
> 유일한 공식 웹사이트는 GitHub Pages에서 운영하는 [cyrilpeng.github.io/Venera-Next/](https://cyrilpeng.github.io/Venera-Next/ko/)입니다. 정식 설치 파일은 [GitHub Releases](https://github.com/CyrilPeng/Venera-Next/releases/latest)에서 받으세요.

워터폴 모드로 읽으면 뷰어를 나가지 않고 다음 회차까지 이어서 볼 수 있습니다. 즐겨찾기 버튼을 길게 누르면 폴더를 고를 필요 없이 작품이 바로 저장됩니다. 밤에 읽을 때나 전자잉크 기기를 쓸 때도 화면을 조절할 수 있습니다. 로컬 파일 가져오기와 오프라인 다운로드, 읽기 통계, 기기 간 동기화도 지원합니다.

Venera와 호환되는 JavaScript 확장 기능을 설치하면 만화를 검색하고 카테고리별로 둘러보거나 즐겨찾기에 추가하고 내려받을 수 있습니다. 로그인, 댓글, 평점 지원 여부는 소스마다 다릅니다.

앱은 중국어 간체, 중국어 번체, 영어, 독일어, 일본어, 한국어를 지원합니다. 기본적으로 시스템 언어를 따르며 **설정 → 앱 → 언어**에서 직접 선택할 수도 있습니다.

**바로가기:** [공식 홈페이지](https://cyrilpeng.github.io/Venera-Next/ko/) · [설치](#download-and-installation) · [사용 방법](#usage-guide) · [만화 소스 작성](doc/api/comic_source.en.md) · [JavaScript API](doc/api/js.en.md) · [업데이트 내역](CHANGELOG.md) · [만화 자막](#comic-subtitles)

> [!IMPORTANT]
> 이 프로젝트는 뷰어, 확장 기능 실행 환경과 별도의 자막 제작 도구를 관리합니다. 만화 소스를 제공하거나 앱에 포함하지 않으며 호스팅하거나 추천하지도 않습니다. 합법적으로 이용할 수 있는 소스를 직접 설정하세요. 콘텐츠와 이용 가능 여부는 해당 확장 기능과 서비스에 따라 달라집니다.

<div align="center">
  <a href="https://github.com/CyrilPeng/Venera-Next">
    <img alt="GitHub 기본 저장소" src="https://img.shields.io/badge/GitHub-Main_repository-181717?style=for-the-badge&logo=github&logoColor=white" />
  </a>
  <a href="https://gitee.com/CyrilPeng/venera-next">
    <img alt="Gitee 중국 미러" src="https://img.shields.io/badge/Gitee-China_mirror-C71D23?style=for-the-badge&logo=gitee&logoColor=white" />
  </a>
</div>

---

<a id="screenshots"></a>
### 1.1 앱 화면

| 홈: 읽기 기록, 나중에 읽기, 새 회차 | 만화 상세 페이지 |
|---|---|
| <a href="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Home.jpg"><img src="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Home.jpg" alt="읽기 기록, 나중에 읽기, 새 회차가 보이는 VeneraNext 홈 화면" width="100%" /></a> | <a href="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Details.jpg"><img src="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Details.jpg" alt="읽기 버튼, 작품 정보, 회차 목록이 보이는 만화 상세 페이지" width="100%" /></a> |

---

<a id="highlights"></a>
## 2. 주요 기능

<a id="track-updates-with-one-long-press"></a>
### 2.1 길게 눌러 새 회차 추적하기

기본 설정에서 만화 상세 페이지의 **즐겨찾기 버튼을 길게 누르면** 폴더 선택 창을 거치지 않고 새 회차를 확인하는 폴더에 추가됩니다. 앱이 자동으로 업데이트를 확인하고 홈에 새 회차가 있는 작품 수와 표지를 표시합니다. 표지를 누른 뒤 상세 페이지에서 읽기 또는 이어 읽기를 선택하세요.

처음 설치하면 이 폴더가 자동으로 만들어집니다(기본 이름: ‘追更’). 빠른 즐겨찾기와 새 회차 확인에 사용할 폴더를 바꾸려면 [즐겨찾기, 나중에 읽기와 새 회차](#favorites-read-later-and-update-tracking)를 참고하세요.

<a id="reading-experience"></a>
### 2.2 읽기 화면

- **워터폴 모드**는 TV를 제외한 기기의 기본 읽기 모드입니다. 회차 끝에 가까워지면 다음 회차를 자동으로 불러옵니다. 위로 스크롤하면 앞서 읽은 회차로 돌아가며 실제로 읽던 위치가 저장됩니다.
- **Android TV와 셋톱박스**에는 별도 TV 앱을 설치할 수 있습니다. 가로 화면, 리모컨 방향키 탐색과 포커스 표시를 지원하고 기본적으로 저메모리 모드에서 한 페이지씩 보여 줍니다. 모바일 앱과 함께 설치할 수 있습니다.
- 세로 연속 모드나 워터폴 모드에서 **양면 페이지 분할**을 켜면 두 쪽을 위아래로 이어 볼 수 있습니다. 기본은 오른쪽이 위에 오며 왼쪽부터 읽도록 순서를 바꿀 수 있습니다.
- **야간 밝기 조절**은 시스템 밝기를 바꾸지 않고 만화 이미지만 어둡게 합니다.
- **전자잉크 화면 새로고침**은 갤러리 모드에서 페이지를 넘길 때 화면을 깜빡여 잔상을 줄입니다. 간격과 깜빡임 방식을 조절할 수 있습니다.
- **만화 상세 페이지**에서 다운로드와 읽기 버튼, 읽던 위치와 새 회차 표시를 바로 확인할 수 있습니다. 마지막으로 선택한 회차 정렬 순서도 기억합니다.

<a id="discovery-favorites-and-data"></a>
### 2.3 탐색, 즐겨찾기와 데이터 관리

- **나중에 읽기:** 읽고 싶은 만화를 따로 모아 홈에서 바로 엽니다.
- **로컬 서재:** 이미지 폴더, CBZ/ZIP/7Z/CB7, PDF, 이미지형 EPUB를 가져와 읽을 수 있습니다. 회차별 하위 폴더와 파일명 자연 정렬을 지원하며 로컬 만화를 CBZ로 내보낼 수도 있습니다.
- **[로컬 만화 자막(실험 기능)](#comic-subtitles)** 번역문을 오프라인에서 읽고 원문이나 번역문으로 여러 회차의 대사를 검색할 수 있습니다.
- **WebDAV:** 기기 간 설정, 즐겨찾기, 읽기 위치 동기화, 로컬 만화 백업, NAS 이미지 폴더 읽기를 각각 설정할 수 있습니다.
- **읽기 통계:** 읽기 기록에서 총 읽기 시간, 읽은 권수와 오래 읽은 작품 순위를 확인합니다.
- **즐겨찾기와 검색 바로가기:** 표지를 모아 보고 자주 찾는 작가나 태그를 검색 바로가기로 저장하세요. 즐겨찾기에 추가한 이미지도 작품별로 볼 수 있습니다.

<a id="core-venera-capabilities-retained"></a>
### 2.4 기본 기능

- **만화 소스 확장:** JavaScript로 검색, 통합 검색, 탐색 페이지, 카테고리, 순위, 태그 번역을 구현할 수 있습니다.
- **읽기 조작:** 갤러리에서 한 장씩 넘기거나 회차 안에서 스크롤할 수 있습니다. 확대와 여러 장 보기도 지원합니다. 터치와 키보드로 조작할 수 있고 Android에서는 음량 버튼으로도 페이지를 넘길 수 있습니다.
- **즐겨찾기와 오프라인 읽기:** 로컬 및 온라인 즐겨찾기, 읽기 기록, 이미지 저장, 다운로드 대기열을 지원합니다. 내려받은 회차는 오프라인에서도 읽을 수 있습니다.
- **소스별 기능:** 확장 기능에 따라 계정, 쿠키, 댓글, 답글, 좋아요, 평점을 지원합니다.
- **여러 기기에서 사용:** WebDAV 앱 데이터 동기화, 가져오기와 내보내기, 자동화를 위한 [헤드리스 명령](doc/user/headless.en.md)을 지원합니다.

---

<a id="download-and-installation"></a>
## 3. 다운로드 및 설치

**이미 사용 중이라면** 앱에서 업데이트를 확인하고 기기에 맞는 패키지를 다운로드하세요. 검증이 끝나면 Android와 TV에서는 시스템 창에서 설치를 승인합니다. Windows 설치 프로그램은 앱 종료 후 열립니다. 다른 형식은 안내에 따라 열거나 저장한 뒤 직접 설치하세요. ‘릴리스 페이지 열기’만 보이면 해당 페이지에서 다운로드하세요.

<a id="android-phones-and-tablets"></a>
### 3.1 Android 휴대폰 및 태블릿

[최신 정식 릴리스](https://github.com/CyrilPeng/Venera-Next/releases/latest)의 Assets에서 APK를 받으세요.

| 파일 | 형식 | 대상 기기 |
|---|---|---|
| `VeneraNext-xxx-android.apk` | 범용 | 대부분의 Android 기기 |
| `VeneraNext-xxx-android-arm64-v8a.apk` | ARM64 | ARM64 앱을 지원하는 기기 |
| `VeneraNext-xxx-android-armeabi-v7a.apk` | ARM32 | 구형 32비트 기기 |
| `VeneraNext-xxx-android-x86_64.apk` | x86_64 | x86_64 기기 또는 에뮬레이터 |

기기의 CPU 종류를 모르면 범용 `VeneraNext-xxx-android.apk`를 선택하세요.

<a id="android-tv"></a>
### 3.2 Android TV

[최신 정식 릴리스](https://github.com/CyrilPeng/Venera-Next/releases/latest)에서 TV용 APK를 받으세요.

| 파일 | 형식 | 대상 기기 |
|---|---|---|
| `VeneraNext-xxx-android-tv.apk` | TV 범용 | 대부분의 Android TV 및 셋톱박스 |
| `VeneraNext-xxx-android-tv-arm64-v8a.apk` | TV ARM64 | ARM64 앱을 지원하는 TV 및 셋톱박스 |
| `VeneraNext-xxx-android-tv-armeabi-v7a.apk` | TV ARM32 | 32비트 운영체제를 사용하는 TV 및 셋톱박스 |
| `VeneraNext-xxx-android-tv-x86_64.apk` | TV x86_64 | x86_64 기기 또는 에뮬레이터 |

어떤 파일을 받을지 모르겠다면 TV 범용 `VeneraNext-xxx-android-tv.apk`를 선택하세요.

APK를 TV로 옮겨 직접 설치하세요. 앱 목록에는 **VeneraNext TV**로 표시됩니다. 모바일 앱과 함께 설치할 수 있으며 데이터는 별도로 관리합니다.

조작법은 [TV 리모컨과 저메모리 모드](#tv-remote-controls-and-low-memory-reading), 설치와 업데이트 방법은 [Android TV 배포 안내](doc/distribution/android_tv.en.md)를 참고하세요.

<a id="windows"></a>
### 3.3 Windows

winget으로 설치하면 같은 패키지 ID로 업데이트할 수 있습니다.

```powershell
winget install --id CyrilPeng.VeneraNext --exact
winget upgrade --id CyrilPeng.VeneraNext --exact
```

[최신 정식 릴리스](https://github.com/CyrilPeng/Venera-Next/releases/latest)에서 `VeneraNext-xxx-windows-installer.exe` 또는 포터블 ZIP을 직접 받을 수도 있습니다. 포터블 버전은 winget이 관리하지 않으므로 직접 업데이트하세요. Microsoft의 심사 때문에 winget에는 GitHub Releases보다 늦게 반영될 수 있습니다. `winget source update`를 실행한 후 다시 확인하세요.

자세한 내용은 [Windows 배포 안내](doc/distribution/windows.en.md)를 참고하세요.

<a id="harmonyos-beta"></a>
<a id="harmonyos"></a>
### 3.4 HarmonyOS

[최신 정식 릴리스](https://github.com/CyrilPeng/Venera-Next/releases/latest)의 Assets에서 HAP 파일을 받으세요.

| 파일 | 형식 | 대상 기기 |
|---|---|---|
| `VeneraNext-xxx-harmonyos-arm64-unsigned.hap` | 서명되지 않은 ARM64 패키지 | API 26 요건을 충족하는 HarmonyOS 휴대폰 및 태블릿 |

같은 릴리스의 `harmonyos-manifest.json`과 `harmonyos-SHA256SUMS`로 HAP를 확인하세요. 앱에서 미서명 HAP를 다운로드하고 검증한 뒤 저장할 수도 있습니다. 업데이트할 때는 기존 키로 서명한 후 설치하세요. [HarmonyOS 설치 안내](doc/distribution/harmonyos-reader.en.md)를 참고하세요.

<a id="linux"></a>
### 3.5 Linux

[최신 정식 릴리스](https://github.com/CyrilPeng/Venera-Next/releases/latest)에서 배포판과 CPU에 맞는 패키지를 받으세요.

| 배포판 / 형식 | 설치 또는 실행 방법 |
|---|---|
| Debian / Ubuntu (DEB) | `sudo apt install ./venera-next_xxx_amd64.deb` (ARM64는 `arm64`) |
| Fedora 등 필수 패키지를 제공하는 배포판(RPM) | `sudo dnf install ./venera-next-xxx.x86_64.rpm` (ARM64는 `aarch64`) |
| Arch Linux (x86_64) | `sudo pacman -U ./venera-next-xxx-x86_64.pkg.tar.zst` |
| AppImage (x86_64 / ARM64) | `chmod +x VeneraNext-xxx-x86_64.AppImage` 실행 후 `./VeneraNext-xxx-x86_64.AppImage` (ARM64는 `aarch64` 파일 사용) |

`xxx`는 다운로드한 파일의 버전 번호로 바꾸세요. RPM과 AppImage는 x86_64와 ARM64를 모두 지원합니다. CPU 아키텍처는 `uname -m`으로 확인할 수 있습니다.

Linux 패키지는 Ubuntu 22.04에서 빌드하며 glibc 2.35 이상이 필요합니다. AppImage에는 GTK 3과 WebKitGTK 4.1이 포함되어 있으며 OpenGL/EGL 호환 그래픽 드라이버가 필요합니다. 필수 패키지, FUSE 문제 해결 및 배포판 호환성은 [Linux 설치 및 배포 안내](doc/distribution/linux.en.md)를 참고하세요.

<a id="ios"></a>
### 3.6 iOS

[최신 정식 릴리스](https://github.com/CyrilPeng/Venera-Next/releases/latest)에서 IPA를 다운로드한 후 AltStore로 iPhone 또는 iPad에 설치하세요. [공식 AltStore 소스 주소](https://raw.githubusercontent.com/CyrilPeng/Venera-Next/main/alt_store.json)를 복사해 AltStore에 추가할 수도 있습니다.

<a id="macos"></a>
### 3.7 macOS

[최신 정식 릴리스](https://github.com/CyrilPeng/Venera-Next/releases/latest)에서 `VeneraNext-xxx.dmg`를 내려받아 열고 VeneraNext를 응용 프로그램 폴더로 드래그하세요.

---

<a id="quick-start"></a>
## 4. 빠른 시작

1. **설치:** [최신 정식 릴리스](https://github.com/CyrilPeng/Venera-Next/releases/latest)에서 기기에 맞는 버전을 설치하세요. TV에는 [Android TV 전용 패키지](#android-tv)를 사용하세요.
2. **만화 추가:** 가지고 있는 파일은 로컬 → 가져오기에서 여세요. 온라인 작품은 만화 소스에서 확장 기능을 설치한 뒤 검색하세요. NAS에 저장한 만화는 설정 → 앱 → WebDAV 만화 서재에서 연결하세요. 세 가지 중 하나만 설정해도 됩니다.
3. **읽기:** 휴대폰과 데스크톱에서는 워터폴, TV에서는 저메모리 한 페이지 보기가 기본입니다. 새 회차를 확인할 작품은 상세 페이지에서 즐겨찾기 버튼을 길게 누르세요. 읽기 모드, 양면 페이지 분할, 야간 밝기는 설정 → 읽기 또는 읽기 화면에서 조절할 수 있습니다.

<a id="usage-guide"></a>
## 5. 사용 방법

<a id="reading-modes-and-progress"></a>
### 5.1 읽기 모드와 진행 상황

| 모드 | 읽는 방향 | 특징 |
|---|---|---|
| 워터폴(TV 이외 기기 기본값) | 위 → 아래 | 회차 경계에서 이웃 회차를 불러와 끊김 없이 이어 읽기 |
| 갤러리 | 왼쪽 → 오른쪽 / 오른쪽 → 왼쪽 / 위 → 아래 | 한 페이지씩 넘기거나 여러 이미지를 한 화면에 표시 |
| 연속 | 왼쪽 → 오른쪽 / 오른쪽 → 왼쪽 / 위 → 아래 | 현재 회차 안에서만 스크롤 |

- **미리 불러오기:** 설정 → 읽기에서 미리 불러올 이미지 수를 정하세요. 늘리면 다음 페이지를 기다리는 시간이 줄어들 수 있지만 데이터와 메모리를 더 사용합니다. 읽기 화면 상단의 설정에서 소스별로 미리 불러올 이미지 수를 조정하거나 자동 재시도를 끌 수 있습니다. 자동 재시도를 꺼도 직접 재시도하거나 새로고침할 수 있습니다.
- **이어 읽기:** 회차와 페이지를 저장합니다. 워터폴 모드에서도 실제로 읽던 회차가 기록됩니다. 상세 페이지의 오름차순과 내림차순은 목록의 표시 순서만 바꿉니다.
- **개별 설정:** 기기별 또는 만화별 읽기 설정을 켜면 매번 다시 조절할 필요가 없습니다.
- **메뉴 잠금:** 도구 모음에서 메뉴를 잠그고 작은 자물쇠를 눌러 해제하세요. 길게 눌러 끌면 가까운 가장자리에 붙습니다. 가로와 세로 위치를 따로 기억하고 사용하지 않을 때는 배경이 사라집니다. 읽기 설정에서 바로 위치를 정할 수도 있습니다. 잠근 동안에도 페이지 넘기기, 스크롤, 확대가 가능합니다. [읽기 메뉴 잠금 안내](doc/user/reader_menu_lock.en.md)
- **여백 자르기:** 세로 연속 모드와 워터폴 모드에서는 만화마다 좌우 여백을 따로 조절할 수 있습니다. 자르기를 끄면 전체 페이지가 다시 표시됩니다. [너비와 여백 자르기 안내](doc/user/reader_width.en.md)

| 분할 전 양면 | 분할하여 위아래로 배치한 모습 |
|---|---|
| <a href="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Single%20Page%20View.jpg"><img src="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Single%20Page%20View.jpg" alt="분할하기 전의 양면 페이지" width="100%" /></a> | <a href="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Double%20Page%20View.jpg"><img src="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Double%20Page%20View.jpg" alt="같은 페이지에 양면 분할을 적용한 모습" width="100%" /></a> |

<a id="tv-remote-controls-and-low-memory-reading"></a>
### 5.2 TV 리모컨과 저메모리 모드

- **일반 화면:** 방향키로 이동하고 선택 버튼 또는 게임패드 A로 실행하세요. 뒤로 버튼이나 게임패드 B로 돌아갑니다. 메뉴 버튼이 있는 리모컨에서는 지원되는 항목의 추가 메뉴를 열 수 있습니다.
- **읽기 화면:** 방향키로 페이지를 넘기거나 스크롤하세요. 선택 버튼으로 메뉴를 열면 방향키는 메뉴 안에서만 작동합니다. 뒤로 버튼을 누르면 메뉴가 먼저 닫히고, 한 번 더 누르면 읽기 위치를 저장하고 뷰어에서 나갑니다.
- **저메모리 기본값:** 한 페이지씩 표시하고 한 페이지를 미리 불러옵니다. 디코딩된 이미지 캐시는 64 MiB, 디코딩할 이미지 크기는 약 207만 화소로 제한합니다. 설정 → 읽기 → TV 저메모리 모드를 끄면 이전 설정으로 돌아가 워터폴 등 다른 모드를 사용할 수 있습니다. 이 옵션은 현재 기기에만 저장되며 백업이나 동기화에 포함되지 않습니다.
- **참고:** 저메모리 모드에서 긴 이미지나 확대 화면이 다소 흐려질 수 있으나 원본 파일은 바뀌지 않습니다. 웹 로그인, 보안 문자 입력, 파일 선택에는 별도의 입력 수단이나 다른 기기가 필요할 수 있습니다.

<a id="nighttime-and-e-ink-reading"></a>
### 5.3 야간 읽기와 전자잉크 화면

- **야간 밝기 조절:** 읽기 설정이나 화면 아래의 빠른 설정에서 켜고 20~100%로 조절하세요. 만화 이미지만 어두워집니다. 앱의 라이트, 다크, 시스템 테마는 설정 → 화면 설정에서 선택합니다.
- **전자잉크:** 갤러리 모드에서 새로고침을 켜면 1~10페이지마다 100~1,500밀리초 동안 화면을 깜빡이게 할 수 있습니다. 검은색, 흰색, 흰색 다음 검은색 중 하나를 선택하세요. 연속 및 워터폴 모드에서는 작동하지 않습니다.

<a id="favorites-read-later-and-update-tracking"></a>
### 5.4 즐겨찾기, 나중에 읽기와 새 회차

만화를 선택하려면 넓은 화면에서는 도구 모음을, 좁은 화면에서는 더보기 메뉴를 사용하세요. 하위 폴더도 정렬할 수 있습니다. 공간이 넉넉하면 도구 모음에 전체 선택, 선택 반전, 선택 해제가 표시됩니다. 데스크톱에서는 Esc 키로 선택이나 검색을 종료합니다. 만화 상세 페이지의 즐겨찾기 패널은 화면 높이를 최대한 활용하며, 고정 도구 모음 오른쪽에 새 폴더 버튼이 있습니다. [즐겨찾기 폴더 및 일괄 작업](doc/user/favorite_folders.en.md)을 참고하세요.

- **즐겨찾기:** 상세 페이지에서 즐겨찾기를 누르고 로컬 폴더나 소스 계정을 선택하세요. 계정 즐겨찾기 지원 여부는 소스에 따라 다릅니다. 즐겨찾기는 목록이나 표지 모음(자동 또는 2~6열)으로 볼 수 있습니다.
- **빠른 즐겨찾기:** 상세 페이지에서 즐겨찾기를 길게 누르면 지정한 로컬 폴더에 바로 추가됩니다. 기본 대상은 새 회차를 확인하는 폴더이며, 설정 → 로컬 즐겨찾기 → 빠른 즐겨찾기에서 변경할 수 있습니다.
- **새 회차:** 홈에서 새 회차를 열어 확인할 폴더를 선택하거나 지금 확인을 눌러 바로 새로고침하세요.
- **나중에 읽기:** 상세 페이지나 로컬 만화 메뉴에서 작품을 추가하거나 삭제하고 홈에서 전체 목록을 확인할 수 있습니다. 만화를 열어도 목록에서 사라지지 않습니다.
- **읽기 통계:** 읽기 기록에서 총 읽은 시간, 읽은 작품 수, 읽은 시간 순위를 확인하고 보관 기간에 따라 기록을 정리할 수 있습니다.
- **읽기 기록:** 목록과 표지 갤러리를 전환하고 열 수를 따로 지정할 수 있습니다. 여러 작품을 선택해 로컬 즐겨찾기 폴더에 추가할 수도 있습니다.
- **검색 바로가기:** 자주 찾는 작가나 태그를 저장해 두고 검색 화면에서 다시 검색할 수 있습니다.

<a id="local-comics-and-offline-downloads"></a>
### 5.5 로컬 만화와 오프라인 다운로드

| 종류 | 가져오기 및 읽기 방식 |
|---|---|
| 이미지 폴더 | 회차별 하위 폴더를 포함해 하나씩 또는 여러 폴더를 한꺼번에 가져옵니다. 표지를 지정할 수 있으며 파일 이름의 숫자를 고려해 정렬합니다. |
| CBZ / ZIP / 7Z / CB7 | 로컬 서재에 압축을 풉니다. 최상위 폴더 아래에 회차별 하위 폴더가 있는 구조도 지원합니다. |
| PDF | 여러 파일을 차례로 가져오며 진행 상황을 확인하거나 취소할 수 있습니다. 각 페이지를 JPEG로 변환해 기기에 저장하고 첫 페이지를 표지로 사용합니다. |
| 이미지 기반 EPUB | EPUB에 지정된 읽기 순서대로 이미지를 가져옵니다. 제목, 작가, 표지, 회차 정보가 있으면 함께 가져옵니다. |
| 소스에서 다운로드한 만화 | 회차를 로컬 서재에 저장해 오프라인에서 읽거나 나중에 내보내고 백업할 수 있습니다. |

CBZ로 내보내기, 다운로드 폴더를 스캔해 목록 복구하기, 회차 삭제, 저장 위치 이전도 가능합니다. PDF와 EPUB을 가져오면 저장 공간이 추가로 필요합니다. 텍스트만 있는 EPUB, SVG로 직접 그린 페이지, 암호화된 PDF, MOBI/AZW/AZW3는 지원하지 않습니다. 폴더 예시, 압축 형식 호환성, 메타데이터 양식은 [로컬 가져오기, CBZ 및 WebDAV 서재 안내](doc/user/import_comic.en.md)를 참고하세요.

<a id="comic-subtitles"></a>
#### 로컬 만화 자막(실험 기능)

‘설정 → 읽기 → 외부 만화 자막(실험 기능)’을 켜세요. 가져온 만화를 열고 상단의 ‘회차 자막’에서 ACBF 자막을 불러오세요. 그림 위에 번역문을 표시하거나 표시를 눌러 대사를 읽을 수 있습니다. 이 책에서 자막을 불러온 여러 회차를 함께 검색할 수 있습니다.

예제 CBZ를 가져온 뒤 ‘회차 자막 → 이 회차의 자막 관리 → 압축 파일에서 자막 불러오기’에서 페이지를 확인하고 저장하세요. 영어를 선택하면 ‘山の下’와 ‘Mountain foot’으로 같은 대사를 찾을 수 있습니다.

[세 페이지 예제 다운로드](https://raw.githubusercontent.com/CyrilPeng/Venera-Next/main/spec/comic-subtitles/fixtures/mountain-path-0.1.cbz) · [자막 불러오기 및 내보내기](doc/user/comic_subtitles.en.md) · [Windows 자막 제작 도구](tool/comic_subtitles/README.md#english-quick-start)

**자막 만들기:** 별도 Windows 도구에서 로컬 문자 인식, 교정, 내보내기를 할 수 있습니다. 외부 번역 서비스는 선택 사항입니다. 설치판과 휴대용 뷰어에는 도구가 포함되지 않으며 Tk가 있는 Python 3.11과 관련 패키지를 따로 설치해야 합니다. 기존 자막을 읽을 때는 필요하지 않습니다. 뷰어는 자동으로 문자를 인식하거나 번역하지 않습니다.

<a id="network-comic-extensions"></a>
### 5.6 온라인 만화 소스

온라인 콘텐츠는 사용자가 설치한 JavaScript 확장 프로그램이 제공합니다. 검색, 탐색, 카테고리, 계정, 즐겨찾기, 댓글 등의 지원 여부는 소스마다 다릅니다. 소스가 댓글의 단일 이미지나 GIF를 스포일러로 표시하면 가림막을 눌러야 이미지를 불러옵니다.

만화 소스 관리에서 호환되는 스크립트의 링크나 파일을 추가하세요. 직접 개발하려면 [만화 소스 개발](#developing-comic-sources)부터 읽어 보세요.

<a id="webdav-data-sync-archives-and-online-library"></a>
### 5.7 WebDAV 데이터 동기화, 만화 백업과 온라인 서재

세 기능은 각각 설정합니다.

| 기능 | 설정 → 앱에서 선택할 항목 | 용도 |
|---|---|---|
| 앱 데이터 동기화 | 데이터 동기화 | 설정, 즐겨찾기, 읽기 기록, 쿠키, 소스 파일을 동기화합니다. 로컬 만화 이미지는 제외됩니다. |
| 만화 백업 | 만화 아카이브 백업 | 로컬 만화를 CBZ로 업로드하거나 서버의 아카이브를 로컬 서재로 내려받습니다. |
| 온라인 서재 | WebDAV 만화 서재 | 서버의 이미지 폴더를 필요할 때 열고 폴더 정보와 이미지를 캐시에 저장합니다. |

온라인 서재에는 이미지 폴더, 회차별 하위 폴더 또는 VeneraNext에서 내보낸 CBZ의 압축을 푼 폴더를 사용할 수 있습니다. `metadata.json` 파일로 제목, 작가, 태그, 회차 정보를 추가할 수 있습니다. 서재는 캐시에 저장된 만화를 먼저 표시한 다음 서버에서 추가되거나 변경된 내용을 확인합니다. 직접 동기화하거나 자동 갱신 주기를 설정할 수 있습니다.

서버의 CBZ/ZIP/7Z/CB7 파일은 서버에서 압축을 풀거나 로컬 서재로 복원한 후 읽을 수 있습니다. [폴더 및 메타데이터 규칙](doc/user/import_comic.en.md#webdav-online-library)을 참고하세요.

<a id="keyword-blocking"></a>
### 5.8 키워드 차단

**설정 → 탐색**에서 만화와 댓글의 차단 키워드를 따로 관리할 수 있습니다. 규칙마다 **문자열 포함**, **단어 단위**, **태그 전체 일치** 중 하나를 고르고 대소문자 구분 여부를 설정하세요. 저장하기 전에 예문으로 시험해 보거나, 만화 목록에서 숨겨진 항목 수를 눌러 차단 사유를 확인하고 규칙을 수정할 수 있습니다. `BL`처럼 짧은 약어는 **단어 단위**를 선택하면 `black`까지 차단하는 일을 피할 수 있습니다.

사용 예와 백업 호환성은 [키워드 차단 및 일치 사유](doc/user/keyword_blocking.en.md)를 참고하세요.

<a id="developing-comic-sources"></a>
## 6. 만화 소스 개발

**외부 확장 프로그램을 개발하려면 다음 자료부터 확인하세요.**

| 문서 | 내용 |
|---|---|
| [만화 소스 개발 안내](doc/api/comic_source.en.md) | 최소 예제, 검색·상세 정보·회차별 데이터 규격, 이미지 요청, 선택 기능 |
| [최소 소스 템플릿](doc/examples/minimal_source.js) | 가상의 API를 사용해 전체 로딩 과정을 보여 주는 JS 예제 파일 |
| [JavaScript API](doc/api/js.en.md) | 네트워크, HTML 파싱, 소스별 저장소, UI, 이미지 처리, 실행 환경의 제약 |
| [로컬 소스 디버깅](doc/development/source_debugging.en.md) | 가져오기, 편집, JavaScript 실행 및 로그 확인 |

중국어 문서: [만화 소스 개발 안내](doc/api/comic_source.zh.md) · [JavaScript API](doc/api/js.zh.md) · [로컬 디버깅](doc/development/source_debugging.zh.md)

확장 API는 Venera와 호환됩니다. 워터폴 모드, 양면 페이지 분할, 야간 밝기 조절은 뷰어가 처리합니다. 소스는 읽기 모드에 관계없이 변하지 않는 작품 및 회차 ID, 올바른 순서의 회차와 이미지, 유효한 업데이트 날짜를 제공해야 합니다.

<a id="faq"></a>
## 7. 자주 묻는 질문

<a id="does-veneranext-include-comic-sources"></a>
### 7.1 VeneraNext에 만화 소스가 포함되어 있나요?

만화 소스나 추천 목록은 기본으로 제공하지 않습니다. 로컬 만화를 가져오거나 적법한 호환 소스 또는 WebDAV 서재를 설정하세요.

<a id="why-are-search-results-or-images-missing"></a>
### 7.2 검색 결과나 이미지가 보이지 않으면 어떻게 해야 하나요?

먼저 소스, 로그인 상태(쿠키), 사이트 접속 가능 여부와 네트워크를 확인하세요. 사이트나 콘텐츠 문제는 해당 소스 관리자에게 문의하세요. 특정 사이트와 관계없이 재현되는 뷰어 또는 확장 실행 환경의 문제는 [기여 안내](CONTRIBUTING.en.md)에 따라 제보해 주세요.

<a id="how-often-are-updates-checked-and-why-are-some-updates-not-flagged"></a>
### 7.3 새 회차는 얼마나 자주 확인하나요? 새 회차가 표시되지 않는 이유는 무엇인가요?

- **자동 확인:** 앱이 실행 중이면 10분마다 확인합니다. 최근 24시간 안에 확인에 성공한 작품은 건너뜁니다. 새 회차 화면에서 지금 확인을 누르면 바로 갱신합니다.
- **새 회차 판정:** 소스가 유효한 업데이트 시각을 제공하고 그 값이 이전과 달라지면 새 회차로 표시합니다. 회차가 추가되더라도 업데이트 시각이 바뀌지 않으면 표시되지 않을 수 있습니다.
- **표시 설정:** 설정 → 탐색 → 썸네일에 업데이트 표시는 만화 썸네일의 표시만 바꿉니다. 새 회차 확인이나 홈 카드에 표시되는 개수에는 영향을 주지 않습니다.

<a id="how-do-i-shrink-strip-comics-on-a-tablet"></a>
### 7.4 태블릿에서 세로로 긴 만화를 줄여서 보려면 어떻게 하나요?

읽기 설정에서 세로 연속 또는 워터폴 모드를 선택한 후 **세로로 긴 만화 축소(한쪽 여백)**를 조절하세요. 한쪽 여백을 20%로 설정하면 이미지 너비가 원래의 60%가 됩니다. 높이도 비율에 맞춰 줄어들고 읽던 위치는 유지됩니다. [세로 만화 크기와 좌우 여백](doc/user/reader_width.en.md)을 참고하세요.

<a id="how-do-i-update-on-windows"></a>
### 7.5 Windows에서는 어떻게 업데이트하나요?

`winget upgrade --id CyrilPeng.VeneraNext --exact`를 실행하세요. GitHub 릴리스가 WinGet에 반영되기까지 시간이 걸릴 수 있습니다. 먼저 `winget source update`를 실행해 보세요. 포터블 버전은 새 파일을 직접 내려받아 교체합니다.

<a id="developer-resources"></a>
## 8. 개발자 자료

- [빌드 및 개발](doc/development/build.en.md): Flutter/Rust, 의존성 버전 고정, 테스트 및 릴리스
- [HarmonyOS 빌드 및 릴리스](doc/development/harmonyos_releases.en.md): 빌드 환경, HAP 검증, 릴리스 절차
- [기여 안내](CONTRIBUTING.en.md) · [의존성 관리](doc/development/dependencies.en.md)
- [Windows 배포](doc/distribution/windows.en.md) · [헤드리스 모드](doc/user/headless.en.md)
- [보안 정책](SECURITY.md) · [행동 강령](CODE_OF_CONDUCT.md) · [문서 목록](doc/README.en.md)

---

<a id="star-history"></a>
## 9. GitHub 스타 추이

<a href="https://www.star-history.com/?repos=CyrilPeng%2Fvenera-next&type=date&legend=top-left">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=CyrilPeng/venera-next&type=date&theme=dark&legend=top-left&sealed_token=2JdfPV5RItrAVJNxNXhSHVr6mVbj9H_y_YMHJio2smj8uoRHGQKgrtY9k0PmbxUf6q0P-dR90ZWZSKlDDaygMd90LT7F0xI-2Bbtiq5muew1iXUSEFJzfouyqu70BiWT-hUeD9BKbFsdVr1knEJDWBqAArkJYIJcJCOYLZ5rUdpFdQ2aBIhT8wTQnOED" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=CyrilPeng/venera-next&type=date&legend=top-left&sealed_token=2JdfPV5RItrAVJNxNXhSHVr6mVbj9H_y_YMHJio2smj8uoRHGQKgrtY9k0PmbxUf6q0P-dR90ZWZSKlDDaygMd90LT7F0xI-2Bbtiq5muew1iXUSEFJzfouyqu70BiWT-hUeD9BKbFsdVr1knEJDWBqAArkJYIJcJCOYLZ5rUdpFdQ2aBIhT8wTQnOED" />
   <img alt="GitHub 스타 추이 그래프" src="https://api.star-history.com/chart?repos=CyrilPeng/venera-next&type=date&legend=top-left&sealed_token=2JdfPV5RItrAVJNxNXhSHVr6mVbj9H_y_YMHJio2smj8uoRHGQKgrtY9k0PmbxUf6q0P-dR90ZWZSKlDDaygMd90LT7F0xI-2Bbtiq5muew1iXUSEFJzfouyqu70BiWT-hUeD9BKbFsdVr1knEJDWBqAArkJYIJcJCOYLZ5rUdpFdQ2aBIhT8wTQnOED" />
 </picture>
</a>

---

<a id="statement"></a>
## 10. 프로젝트 운영 범위

이 프로젝트는 VeneraNext 뷰어와 확장 기능 실행 환경, 자막 제작 도구를 관리합니다. **어떤 만화 소스도 제공하거나 앱에 포함하지 않으며, 소스를 호스팅하거나 추천하지 않습니다. 소스 사이트의 콘텐츠도 관리하지 않습니다.**

온라인 읽기에는 JavaScript API와 호환되는 확장 프로그램이 필요합니다. 적법한 소스를 설정할 책임은 사용자에게 있습니다. 검색 결과, 회차 및 이미지 로딩, 콘텐츠 저작권은 해당 사이트와 소스 구현에 따라 달라집니다.

**만화 소스, 소스 사이트의 콘텐츠, 특정 작품의 제공 여부 또는 저작권에 관한 이슈는 등록하지 마세요. 이러한 이슈는 종료됩니다.**

---

<a id="sponsors"></a>
## 11. 후원

[![Ko-fi에서 VeneraNext 후원하기](https://img.shields.io/badge/Ko--fi-Sponsor-FF5E5B?style=for-the-badge&logo=kofi&logoColor=white)](https://ko-fi.com/cyrilpeng)
[![Afdian에서 VeneraNext 후원하기](https://img.shields.io/badge/Afdian-Sponsor-ff69b4?style=for-the-badge)](https://ifdian.net/a/cyril)

VeneraNext는 무료 오픈 소스 프로젝트입니다. 자발적인 후원은 프로젝트를 꾸준히 유지하는 데 도움이 됩니다.

[개별 감사 및 공동 감사 명단](https://cyrilpeng.github.io/Venera-Next/ko/sponsors/) · [후원자 명단 운영 원칙](SPONSORS.md)(중국어)

---

<a id="acknowledgements"></a>
## 12. 감사의 말

개발, 번역, 테스트에 참여하고 의견을 보내 주신 분들과 프로젝트를 후원해 주신 모든 분께 감사드립니다.

| 프로젝트 및 단체 | 지원 내용 |
|---|---|
| [Venera](https://github.com/venera-app/venera) | 만화 뷰어와 만화 소스 확장 기능의 기반 |
| [EhTagTranslation](https://github.com/EhTagTranslation/Database) | 태그의 중국어 번역 데이터 |
| [SignPath Foundation](https://signpath.org/) | 오픈 소스 프로젝트에 Windows 코드 서명 인증서 무상 제공 |
| [LINUX DO](https://linux.do/) | 커뮤니티의 정보 공유와 사용자 의견 |

<a id="license"></a>
## 13. 라이선스

이 프로젝트에는 GPL-3.0 라이선스가 적용됩니다.
