#pragma once
#include <string>

struct AppConfig {
    // Docker-compatible API endpoint. With the Podman rework this is the
    // QEMU user-mode hostfwd on localhost, never a guest/TAP IP.
    std::wstring dockerEndpoint = L"127.0.0.1";
    int dockerPort = 2375;

    // VM settings
    std::wstring vmRam = L"2G";
    std::wstring vmCpu = L"2";
    std::wstring vmDiskSize = L"16G";
    std::wstring accel = L"tcg";   // QEMU accelerator; "whpx" only opt-in
    int qmpPort = 4445;            // QMP monitor, bound to 127.0.0.1

    // Resolved paths
    std::wstring appDir;    // directory containing Dockless.exe
    std::wstring dataRoot;  // writable root (%LOCALAPPDATA%\Dockless or portable data)

    static AppConfig Load(const std::wstring& appDir);

    std::wstring DataPath(const std::wstring& relative) const;
    std::wstring LogPath() const;        // <data>\data\logs\vm_log.txt
    std::wstring StatePath() const;      // <data>\data\state
    std::wstring UserConfigPath() const; // <data>\config\config.xml
};
