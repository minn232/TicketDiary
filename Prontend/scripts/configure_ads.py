#!/usr/bin/env python3
"""Prepare native AdMob IDs, Flutter build defines and an app-ads.txt artifact.

No account changes, network requests, deployment or app builds are performed.
Copy APP_ADS_TXT verbatim from AdMob; never use a made-up publisher ID.
"""

import argparse
import json
import re
import sys
from pathlib import Path
from urllib.parse import urlsplit


ROOT = Path(__file__).resolve().parents[1]
TEST_PUBLISHER = "3940256099942544"
APP_ID = re.compile(r"ca-app-pub-(\d{16})~\d{10}")
UNIT_ID = re.compile(r"ca-app-pub-(\d{16})/\d{10}")


def prepare(root: Path, config: dict, platform: str) -> dict[Path, str]:
    """Validate everything before producing the complete set of file changes."""
    if not isinstance(config, dict):
        raise ValueError("설정 파일은 JSON 객체여야 합니다.")
    key = platform.upper()
    app_id = config.get(f"ADMOB_{key}_APP_ID", "")
    unit_id = config.get(f"ADMOB_{key}_NEWS_UNIT_ID", "")
    app_match = APP_ID.fullmatch(app_id) if isinstance(app_id, str) else None
    unit_match = UNIT_ID.fullmatch(unit_id) if isinstance(unit_id, str) else None
    if not app_match or not unit_match:
        raise ValueError(f"{key} 앱 ID(~ 포함)와 네이티브 광고 단위 ID(/ 포함)를 입력하세요.")
    publisher = app_match.group(1)
    if publisher == TEST_PUBLISHER or unit_match.group(1) == TEST_PUBLISHER:
        raise ValueError("실제 광고 설정에는 Google 테스트 ID를 사용할 수 없습니다.")
    if publisher != unit_match.group(1):
        raise ValueError("앱 ID와 광고 단위 ID의 게시자 번호가 다릅니다.")

    snippet = config.get("APP_ADS_TXT", "")
    if not isinstance(snippet, str) or not snippet.strip():
        raise ValueError("AdMob에서 복사한 app-ads.txt 스니펫을 APP_ADS_TXT에 입력하세요.")
    if any(ord(c) < 32 and c not in "\n\r\t" for c in snippet):
        raise ValueError("APP_ADS_TXT에는 일반 텍스트만 입력하세요.")
    direct_seller_found = False
    for line in snippet.splitlines():
        fields = [s.strip() for s in line.split("#", 1)[0].split(",")]
        if not fields[0]:
            continue
        if len(fields) not in (3, 4):
            raise ValueError("app-ads.txt 스니펫의 형식을 확인하세요.")
        if fields[0].lower() == "google.com" and fields[2].upper() == "DIRECT":
            if fields[1] != f"pub-{publisher}":
                raise ValueError("app-ads.txt의 Google DIRECT 게시자 번호가 앱 ID와 다릅니다.")
            direct_seller_found = True
    if not direct_seller_found:
        raise ValueError("app-ads.txt에 본인 Google 게시자 ID의 DIRECT 항목이 필요합니다.")

    api_url = config.get("API_BASE_URL", "")
    if not isinstance(api_url, str):
        raise ValueError("API_BASE_URL에는 운영 HTTPS 주소를 입력하세요.")
    url = urlsplit(api_url)
    if (url.scheme != "https" or not url.hostname or url.username or url.password
            or url.hostname in {"localhost", "127.0.0.1", "::1"}
            or url.query or url.fragment):
        raise ValueError("API_BASE_URL에는 인증정보·쿼리가 없는 운영 HTTPS 주소를 입력하세요.")

    if platform == "ios":
        native_path = root / "ios/Runner/Info.plist"
        pattern = r"(<key>GADApplicationIdentifier</key>\s*<string>)[^<]*(</string>)"
    else:
        native_path = root / "android/app/src/main/AndroidManifest.xml"
        pattern = (r'(<meta-data\s+android:name="com\.google\.android\.gms\.ads\.APPLICATION_ID"'
                   r'\s+android:value=")[^"]*(")')
    native_text, count = re.subn(
        pattern, lambda match: match.group(1) + app_id + match.group(2),
        native_path.read_text(encoding="utf-8"),
    )
    if count != 1:
        raise ValueError(f"{native_path.name}의 AdMob 앱 ID 항목이 정확히 하나여야 합니다.")

    # Only selected-platform configuration goes into this build artifact.
    # The other platform's checked-in/test configuration is left untouched.
    defines = {
        "API_BASE_URL": api_url,
        "NEWS_ADS_ENABLED": True,
        "NEWS_ADS_TEST": False,
        f"ADMOB_{key}_NEWS_UNIT_ID": unit_id,
    }
    output = root / "build/admob" / platform
    return {
        native_path: native_text,
        root / "app-ads.txt": snippet.strip() + "\n",
        output / "defines.json": json.dumps(defines, ensure_ascii=False, indent=2) + "\n",
        output / "app-ads.txt": snippet.strip() + "\n",
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", choices=("ios", "android"), required=True)
    parser.add_argument("--config", type=Path, default=ROOT / "ads.production.local.json")
    parser.add_argument("--check", action="store_true", help="검증만 수행하고 파일을 변경하지 않음")
    args = parser.parse_args()
    try:
        config = json.loads(args.config.read_text(encoding="utf-8"))
        files = prepare(ROOT, config, args.platform)
        if args.check:
            print("광고 설정 형식 검증 완료. 계정 승인·광고 단위 유형·실제 송출은 별도 확인 필요.")
            return 0
        for path, content in files.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8")
    except (OSError, ValueError) as error:
        print(f"설정하지 못했습니다: {error}", file=sys.stderr)
        return 1
    print("선택한 플랫폼의 네이티브 앱 ID와 배포용 파일을 준비했습니다.")
    print(f"게시할 파일: build/admob/{args.platform}/app-ads.txt (서버 업로드는 별도)")
    build = "ipa" if args.platform == "ios" else "appbundle"
    export = " --export-options-plist=ios/ExportOptions-AppStore.plist" if args.platform == "ios" else ""
    print(f"flutter build {build} --release{export} --dart-define-from-file=build/admob/{args.platform}/defines.json")
    print("실제 광고 송출은 AdMob 앱 인증·준비 상태 검토 및 동의 설정 완료 후 확인하세요.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
