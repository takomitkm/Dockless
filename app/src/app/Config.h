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

    // Host proxy exposed to the guest through QEMU user networking.
    // QEMU maps its gateway 10.0.2.2 to the host loopback, so the guest
    // proxy address is fixed at 10.0.2.2 and only the host port matters.
    bool proxyEnabled = false;
    std::wstring proxyScheme = L"http";   // http or socks5
    std::wstring proxyHost = L"127.0.0.1";
    int proxyPort = 7890;
    std::wstring guestProxyAddress = L"10.0.2.2";

    // Resolved paths
    std::wstring appDir;    // directory containing Dockless.exe
    std::wstring dataRoot;  // writable root (%LOCALAPPDATA%\Dockless or portable data)

    static AppConfig Load(const std::wstring& appDir);

    std::wstring DataPath(const std::wstring& relative) const;
    std::wstring LogPath() const;        // <data>\data\logs\vm_log.txt
    std::wstring StatePath() const;      // <data>\data\state
    std::wstring UserConfigPath() const; // <data>\config\config.xml
};
