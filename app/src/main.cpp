#include <windows.h>
#include <string>
#include "app/Window.h"
#include "app/Config.h"

static std::wstring GetExecutableDir() {
    wchar_t exePath[MAX_PATH] = { 0 };
    DWORD len = GetModuleFileNameW(nullptr, exePath, MAX_PATH);
    std::wstring path(exePath, len);
    size_t lastSlash = path.find_last_of(L"\\/");
    if (lastSlash != std::wstring::npos) {
        path = path.substr(0, lastSlash);
    }
    return path;
}

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE hPrevInstance, PWSTR pCmdLine, int nCmdShow) {
    UNREFERENCED_PARAMETER(hInstance);
    UNREFERENCED_PARAMETER(hPrevInstance);
    UNREFERENCED_PARAMETER(pCmdLine);
    UNREFERENCED_PARAMETER(nCmdShow);

    // Initialize COM for WIC and Direct2D
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    if (FAILED(hr)) return -1;

    // Prevent multiple instances of the app. Use the session-local namespace:
    // a per-user app must not require SeCreateGlobalPrivilege.
    HANDLE hMutex = CreateMutexW(nullptr, TRUE, L"Local\\DocklessAppSingleInstanceMutex");
    if (hMutex != nullptr && GetLastError() == ERROR_ALREADY_EXISTS) {
        HWND hwndExisting = FindWindowW(L"DocklessWindowClass", nullptr);
        if (hwndExisting) {
            ShowWindow(hwndExisting, SW_SHOW);
            ShowWindow(hwndExisting, SW_RESTORE);
            SetForegroundWindow(hwndExisting);
        }
        CloseHandle(hMutex);
        CoUninitialize();
        return 0;
    }

    try {
        // Load configuration from the executable's own directory. The old
        // code used a fragile "../../config.xml" relative to the CWD.
        std::wstring exeDir = GetExecutableDir();
        AppConfig config = AppConfig::Load(exeDir);

        Window window(1220, 770, L"Dockless", config);

        while (window.ProcessMessages()) {
            Sleep(1);
        }
    } catch (const std::exception& e) {
        int len = MultiByteToWideChar(CP_UTF8, 0, e.what(), -1, nullptr, 0);
        std::wstring wmsg(len, 0);
        MultiByteToWideChar(CP_UTF8, 0, e.what(), -1, &wmsg[0], len);
        MessageBoxW(nullptr, wmsg.c_str(), L"Application Crash", MB_ICONERROR | MB_OK);
    } catch (...) {
        MessageBoxW(nullptr, L"Unknown application error occurred", L"Error", MB_ICONERROR | MB_OK);
    }

    if (hMutex) {
        CloseHandle(hMutex);
    }
    CoUninitialize();
    return 0;
}
