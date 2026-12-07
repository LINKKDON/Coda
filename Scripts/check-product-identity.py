#!/usr/bin/env python3
"""Offline consistency checks for the fork's build/runtime/release identity.

No credentials, network, Apple SDK or installed application is accessed.
"""
from pathlib import Path
import plistlib
import re

ROOT = Path(__file__).resolve().parent.parent


def text(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def check() -> None:
    settings = dict(re.findall(r"^(CODA_\w+)\s*=\s*(.+)$", text("Config/AppIdentity.xcconfig"), re.M))
    bundle = settings["CODA_BUNDLE_IDENTIFIER"]
    repo = settings["CODA_REPOSITORY"]
    display = settings["CODA_DISPLAY_NAME"]
    assert len(repo.split("/")) == 2, "Expected owner/repository"
    assert settings["CODA_DEVELOPER_NAME"] == repo.split("/")[0], "Developer/repository mismatch"
    assert re.fullmatch(r"[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+){2,}", bundle), "Invalid bundle identifier"
    assert settings["CODA_DEVELOPMENT_BUNDLE_IDENTIFIER"] == "$(CODA_BUNDLE_IDENTIFIER).dev"
    assert settings["CODA_APP_NAME"] == "Coda", "SwiftPM product name must remain Coda"
    assert display == "Coda", "User-facing brand must remain Coda"
    assert bundle == "io.github.linkkdon.coda", "Fork namespace must remain isolated"
    assert repo == "LINKKDON/Coda", "Fork release repository must remain isolated"

    identity = text("Sources/Coda/Core/CodaIdentity.swift")
    assert f'static let releaseBundleIdentifier = "{bundle}"' in identity, "Swift/config identity mismatch"
    assert f'?? "{repo}"' in identity, "Swift/config release repository mismatch"
    assert 'case deviceDevelopmentBundleIdentifier: return deviceDevelopmentBundleIdentifier' in identity, "Device development namespace must remain isolated"
    assert '"Coda LINKKDON" : "Coda LINKKDON Dev"' in identity, "Sync folders must remain fork-isolated"
    assert 'static let loginTransferFormat = "coda-link-login"' in identity, "Keep the existing internal transfer format"
    assert 'manifest.application == CodaIdentity.releaseBundleIdentifier' in text("Sources/Coda/Core/Sync/SyncRepository.swift")
    assert 'Manifest(application: CodaIdentity.releaseBundleIdentifier' in text("Sources/Coda/Core/Sync/SyncRepository.swift")
    assert text("Sources/Coda/Core/Storage/MusicAccountManager.swift").count("CodaIdentity.loginTransferFormat") == 2

    ios = ROOT / "Sources/iOS&iPadOS/Config"
    info = plistlib.loads((ios / "Info.plist").read_bytes())
    assert info["CodaReleaseRepository"] == "$(CODA_REPOSITORY)"
    assert info["CodaDeveloperName"] == "$(CODA_DEVELOPER_NAME)"
    plistlib.loads((ios / "CodaIOS.entitlements").read_bytes())
    assert "INFOPLIST_KEY_CFBundleDisplayName = $(CODA_DISPLAY_NAME)" in (ios / "Shared.xcconfig").read_text()
    for path in ("ios/project.yml", "ios/CodaIOS.xcodeproj/project.pbxproj"):
        assert not re.search(r"DEVELOPMENT_TEAM\s*[:=]\s*[A-Z0-9]{10}", text(path)), f"Committed signing team: {path}"
    release = text(".github/workflows/release.yml")
    assert '[ "$GITHUB_REPOSITORY" = "$REPO" ]' in release, "Missing release repository guard"
    assert 'echo "DISPLAY_NAME=$DISPLAY_NAME" >> "$GITHUB_ENV"' in release
    assert '.build/app/$DISPLAY_NAME.app' in release
    assert 'APP_BUNDLE="$BUILD_DIR/$DISPLAY_NAME.app"' in text("Scripts/build-app.sh")
    shell_identity = text("Scripts/app-identity.sh")
    assert 'DEV_DISPLAY_NAME="$DISPLAY_NAME Dev"' in shell_identity, "Development display must remain Coda Dev"
    assert 'DEV_INSTALL_NAME="$APP_NAME LINKKDON Dev"' in shell_identity, "Development install name must avoid upstream collisions"
    deployment = text("Scripts/deploy-mac-dev.sh")
    assert '"$DEV_DISPLAY_NAME" "$DEV_INSTALL_NAME"' in deployment, "Pass display and install names independently"
    assert "destination = '/Applications/' + dev_install_name + '.app'" in deployment
    assert "staged = temporary + '/' + dev_install_name + '.app'" in deployment
    assert 'CFBundleDisplayName=dev_display_name' in deployment

    # Historical records, notices and rejection fixtures deliberately retain
    # provenance. Operational sources and publishing pages must not inherit it.
    legacy = ("wow.caicai.coda", "Wow-CaiCai/Coda", "t.me/+pn4N_e-CBCZiMTc9")
    for directory in ("Sources", "Scripts", "ios", ".github", "site"):
        for path in (ROOT / directory).rglob("*"):
            if path == Path(__file__).resolve() or not path.is_file():
                continue
            if path.suffix not in (".swift", ".sh", ".py", ".xcconfig", ".pbxproj", ".yml", ".plist", ".html"):
                continue
            content = path.read_text(encoding="utf-8")
            assert not any(value in content for value in legacy), f"Upstream operational identity: {path.relative_to(ROOT)}"
    assert 'var communityURL: URL? { nil }' in text("Sources/Coda/Core/AppAboutInfo.swift")
    print(f"Product identity consistent: {display} | {bundle} | {repo}")


if __name__ == "__main__":
    check()
