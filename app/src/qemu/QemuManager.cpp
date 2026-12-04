#include "QemuManager.h"
#include <vector>

QemuManager::QemuManager(const std::wstring& qemuPath) : m_qemuPath(qemuPath), m_hProcess(nullptr) {
}

QemuManager::~QemuManager() {
    StopVM();
}

bool QemuManager::StartVM() {
    if (IsRunning()) return true;

    // Launch the same script the GUI uses. m_qemuPath is expected to be the
    // app root (the directory that contains scripts\start_vm.bat).
    std::wstring scriptPath = m_qemuPath + L"\\scripts\\start_vm.bat";
    std::wstring cmd = L"cmd.exe /c \"\"" + scriptPath + L"\"\"";

    STARTUPINFOW si = { sizeof(si) };
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE;
    PROCESS_INFORMATION pi = { 0 };

    if (CreateProcessW(nullptr, &cmd[0], nullptr, nullptr, FALSE,
                       CREATE_NO_WINDOW | ABOVE_NORMAL_PRIORITY_CLASS,
                       nullptr, m_qemuPath.c_str(), &si, &pi)) {
        m_hProcess = pi.hProcess;
        CloseHandle(pi.hThread);
        return true;
    }
    return false;
}

bool QemuManager::StopVM() {
    if (m_hProcess) {
        TerminateProcess(m_hProcess, 0);
        CloseHandle(m_hProcess);
        m_hProcess = nullptr;
    }
    return true;
}

bool QemuManager::IsRunning() const {
    if (!m_hProcess) return false;

    DWORD exitCode = 0;
    if (GetExitCodeProcess(m_hProcess, &exitCode)) {
        return exitCode == STILL_ACTIVE;
    }
    return false;
}
