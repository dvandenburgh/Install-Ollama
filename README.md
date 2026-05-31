# Install-Ollama

A PowerShell script that performs a fresh, unattended install of [Ollama](https://ollama.com) on Windows 11 to **any drive you choose** — not just `C:` — and points the model store at a custom directory.

The Windows installer offers no GUI prompt for an install location and dumps everything (program files *and* multi-gigabyte model weights) under `C:\Users\<you>\AppData\Local\Programs\Ollama` and `C:\Users\<you>\.ollama\models`. This script fixes both in one shot.

## What it does

- Sets `OLLAMA_MODELS` **before** launching Ollama, then force-restarts the service so the running process actually inherits the new path (the step most manual guides get wrong).
- Runs `OllamaSetup.exe` silently with the `/DIR` flag to place program files on your chosen drive.
- Migrates any pre-existing models out of the default `.ollama\models` folder (a no-op on a clean machine).
- Waits for the local server, verifies the install, and optionally pulls a model.

## Requirements

- Windows 11 (works on Windows 10 as well)
- PowerShell 5.1+ (built in) or PowerShell 7+
- Internet access to download the installer
- Admin rights **only** if you use `-Scope Machine` or install under `Program Files`

## Usage

Run from a PowerShell prompt in the folder containing the script:

```powershell
.\Install-Ollama.ps1 -InstallDir "D:\Ollama"
```

Put both program files and models on an `H:` drive:

```powershell
.\Install-Ollama.ps1 -InstallDir "H:\Ollama"
```

Separate the program files and models, and pull a model at the end:

```powershell
.\Install-Ollama.ps1 -InstallDir "H:\Ollama" -ModelsDir "H:\OllamaModels" -Model "llama3.1"
```

> If script execution is blocked, allow it for the current session:
> ```powershell
> Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
> ```

## Parameters

| Parameter     | Default                  | Description                                                                 |
|---------------|--------------------------|-----------------------------------------------------------------------------|
| `-InstallDir` | `D:\Ollama`              | Where the Ollama program files are installed (passed to the installer's `/DIR`). |
| `-ModelsDir`  | `<InstallDir>\models`    | Where model weights are stored (sets `OLLAMA_MODELS`).                       |
| `-Scope`      | `User`                   | Environment-variable scope. `User` needs no admin; `Machine` requires an elevated shell. |
| `-Model`      | *(none)*                 | Optional model to `pull` after install, e.g. `llama3.1` or `qwen2.5:14b`.   |

## How it works

Ollama has two independent locations:

1. **Application binaries** — set by the installer's `/DIR` argument (the installer is built with Inno Setup, which accepts standard unattended flags).
2. **Model weights** — set by the `OLLAMA_MODELS` environment variable. These are the real space consumers, often tens to hundreds of GB.

A process reads its environment block at launch from its parent, not live from the registry. So the persistent variable alone won't reach Ollama if it was already running. The script sets `OLLAMA_MODELS` in the current process *and* persistently, then restarts Ollama so it inherits the value — no reboot required.

## Notes

- Open a **new** terminal after installing to get `ollama` on your `PATH`; the installer only adds it for new shells.
- Use a real fixed/internal disk for the target drive. If models live on a removable or network drive that isn't mounted at boot, Ollama will fail to locate them on startup.
- GPU detection and acceleration work the same regardless of where the binaries or models live — no extra configuration needed.
- Models on a slower disk load more slowly the first time (read into VRAM/RAM), but inference speed once loaded is unaffected.

## License

MIT
