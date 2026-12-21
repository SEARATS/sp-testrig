"""Per-game settings for the rig's local Proton installation."""
import os
import subprocess
from pathlib import Path

user_settings = {}
if os.environ.get("SteamAppId") == "1286220":
    user_settings["WINEDLLOVERRIDES"] = "winhttp=n,b"
    # The Dozen GPU-P driver can expose fewer Vulkan features than DXVK needs.
    # This game's D3D11 calls can also use Wine's OpenGL renderer on Mesa D3D12.
    user_settings["PROTON_USE_WINED3D"] = "1"
    user_settings["GALLIUM_DRIVER"] = "d3d12"
    rig = Path.home() / ".local/share/rats"
    game = Path(os.environ.get("STEAM_COMPAT_INSTALL_PATH", ""))
    if (game / "Sea Power.exe").is_file():
        with (rig / "keel-install.log").open("w") as log:
            subprocess.run(
                ["bash", str(rig / "rig.sh"), "install-files", "-NonInteractive"],
                env={**os.environ, "RIG_BEPINEX_ARCHIVE": str(rig / "bepinex.zip")},
                stdout=log,
                stderr=subprocess.STDOUT,
                check=False,  # Unmodded play is possible before subscribing to Keel.
            )
