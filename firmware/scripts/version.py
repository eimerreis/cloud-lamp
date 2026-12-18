# PlatformIO pre-build script: injects the firmware version as FIRMWARE_VERSION.
#
# CI sets CLOUD_LAMP_VERSION from the git tag (v1.2.3 -> 1.2.3); local builds
# report "dev".
import os
import re

Import("env")  # noqa: F821 (provided by PlatformIO/SCons)

version = os.environ.get("CLOUD_LAMP_VERSION", "").strip() or "dev"
if not re.fullmatch(r"[0-9A-Za-z.+-]{1,31}", version):
    raise ValueError(f"CLOUD_LAMP_VERSION has an invalid format: {version!r}")

env.Append(CPPDEFINES=[("FIRMWARE_VERSION", env.StringifyMacro(version))])  # noqa: F821
print(f"Cloud Lamp firmware version: {version}")
