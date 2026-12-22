<div align="center">
  <a href="README.md">简体中文</a> | <a href="README.en.md">English</a> | <a href="README.de.md">Deutsch</a> | <a href="README.ja.md">日本語</a> | <strong>한국어</strong>
  <br><br>
  <img src="assets/readme_logo.png" alt="VeneraNext" width="200" />

  # VeneraNext

  [![Release](https://img.shields.io/github/v/release/CyrilPeng/venera-next?label=Release&color=10B981&style=flat-square)](https://github.com/CyrilPeng/venera-next/releases/latest)
  ![License](https://img.shields.io/badge/License-GPL--3.0-10B981?style=flat-square)
</div>

## 프로젝트 소개

[VeneraNext](https://github.com/CyrilPeng/venera-next)는 [Venera](https://github.com/venera-app/venera)를 기반으로 계속 개발하는 Flutter 만화 리더입니다. Android, Android TV, Windows, Linux, iOS, macOS와 HarmonyOS를 지원합니다.

> [!WARNING]
> **veneranext.click은 VeneraNext와 관계가 없습니다.** 출처가 불분명한 사이트에서 설치 파일을 내려받지 마세요.
>
> 공식 홈페이지는 [cyrilpeng.github.io/Venera-Next](https://cyrilpeng.github.io/Venera-Next/) 하나이며, 정식 설치 파일은 [GitHub Releases](https://github.com/CyrilPeng/Venera-Next/releases/latest)에서 받을 수 있습니다.

앱 인터페이스는 중국어 간체, 중국어 번체, 영어, 독일어, 일본어와 한국어를 지원합니다. **설정 → 앱 → 언어**에서 선택하거나 시스템 언어를 따를 수 있습니다.

## 주요 기능

- 폭포식, 연속식, 갤러리 읽기 모드와 장 간 연속 읽기
- 로컬 만화 가져오기, 오프라인 읽기, 검색, 즐겨찾기와 나중에 읽기
- JavaScript 만화 소스 확장, 로그인, 댓글과 평점 지원
- WebDAV 데이터 동기화, 아카이브 백업과 원격 만화 라이브러리
- Windows, Linux, Android, iOS, macOS, Android TV와 HarmonyOS용 패키지

검색 결과와 만화 내용은 사용자가 추가한 만화 소스에 따라 달라집니다. 이 프로젝트는 만화 소스나 소스 사이트 콘텐츠를 제공하거나 호스팅하지 않습니다.

## 다운로드 및 설치

최신 패키지는 [공식 홈페이지](https://cyrilpeng.github.io/Venera-Next/#install) 또는 [GitHub Releases](https://github.com/CyrilPeng/Venera-Next/releases/latest)에서 받으세요. Windows에서는 설치 프로그램 또는 portable ZIP을 사용할 수 있고, Android와 HarmonyOS는 기기에 맞는 패키지를 선택해야 합니다. HarmonyOS HAP는 같은 릴리스의 설치 안내와 서명을 확인한 뒤 설치하세요.

## 빠른 시작

1. 앱을 설치하고 만화 소스를 추가합니다.
2. 검색 또는 탐색에서 작품을 열고 장을 선택합니다.
3. 읽기 모드와 밝기, 야간 읽기 설정을 조정합니다.
4. 여러 기기에서 사용할 경우 설정의 앱 → 데이터 동기화에서 WebDAV를 구성합니다.

## 개발자 안내

- [만화 소스 API](doc/api/comic_source.en.md)
- [JavaScript API](doc/api/js.en.md)
- [프로젝트 개발 문서](doc/development/)
- [변경 로그](CHANGELOG.md)

## 후원

VeneraNext는 무료 오픈 소스이며 자발적인 후원으로 유지됩니다.

[![Ko-fi에서 후원](https://img.shields.io/badge/Ko--fi-Sponsor-FF5E5B?style=for-the-badge&logo=kofi&logoColor=white)](https://ko-fi.com/cyrilpeng)
[![爱发电 후원](https://img.shields.io/badge/爱发电-Sponsor-ff69b4?style=for-the-badge)](https://ifdian.net/a/cyril)

[개별 및 공동 감사 목록](https://cyrilpeng.github.io/Venera-Next/sponsors/)에서 후원자 명단을 확인할 수 있습니다.

## 감사의 말

### 오픈 소스 프로젝트

리더와 확장 기능의 기반을 제공한 [Venera](https://github.com/venera-app/venera)와 중국어 태그 번역을 제공한 [EhTagTranslation](https://github.com/EhTagTranslation/Database)에 감사드립니다.

### 서명과 커뮤니티

오픈 소스 프로젝트에 무료 Windows 코드 서명 인증서를 제공한 [SignPath Foundation](https://signpath.org/)에 감사드립니다.

교류와 지원을 제공한 [LINUX DO](https://linux.do/) 커뮤니티에도 감사드립니다.

### 기여자와 후원자

모든 기여자와 후원자에게 감사드립니다.

## 라이선스

이 프로젝트는 GPL-3.0 라이선스로 배포됩니다.
