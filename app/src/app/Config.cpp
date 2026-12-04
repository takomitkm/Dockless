#include "Config.h"
#include <fstream>
#include <sstream>
#include <regex>
#include <windows.h>

namespace {

bool FileExists(const std::wstring& path) {
    DWORD attrs = GetFileAttributesW(path.c_str());
    return attrs != INVALID_FILE_ATTRIBUTES && !(attrs & FILE_ATTRIBUTE_DIRECTORY);
}

bool DirectoryExists(const std::wstring& path) {
    DWORD attrs = GetFileAttributesW(path.c_str());
    return attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY);
}

std::wstring GetEnvW(const wchar_t* name) {
    DWORD len = GetEnvironmentVariableW(name, nullptr, 0);
    if (len == 0) return L"";
    std::wstring value(len, L'\0');
    GetEnvironmentVariableW(name, &value[0], len);
    if (!value.empty() && value.back() == L'\0') value.pop_back();
    return value;
}

std::wstring JoinPath(const std::wstring& a, const std::wstring& b) {
    if (a.empty()) return b;
    if (b.empty()) return a;
    wchar_t last = a.back();
    if (last == L'\\' || last == L'/') return a + b;
    return a + L"\\" + b;
}

// Create every missing component of a directory path (like mkdir -p).
void EnsureDirectory(const std::wstring& path) {
    if (path.empty() || DirectoryExists(path)) return;
    size_t pos = path.find_last_of(L"\\/");
    if (pos != std::wstring::npos && pos > 2) {
        EnsureDirectory(path.substr(0, pos));
    }
    CreateDirectoryW(path.c_str(), nullptr);
}

std::string ReadFileUtf8(const std::wstring& path) {
    std::ifstream file(path, std::ios::binary);
    if (!file.is_open()) return "";
    std::stringstream buffer;
    buffer << file.rdbuf();
    return buffer.str();
}

void ParseInto(AppConfig& config, const std::string& content) {
    std::smatch match;

    if (std::regex_search(content, match, std::regex("<Endpoint>http://([^:/]+):(\\d+)</Endpoint>"))) {
        std::string host = match[1].str();
        config.dockerEndpoint = std::wstring(host.begin(), host.end());
        config.dockerPort = std::stoi(match[2].str());
    }
    if (std::regex_search(content, match, std::regex("<Ram>([^<]+)</Ram>"))) {
        std::string val = match[1].str();
        config.vmRam = std::wstring(val.begin(), val.end());
    }
    if (std::regex_search(content, match, std::regex("<Cpu>([^<]+)</Cpu>"))) {
        std::string val = match[1].str();
        config.vmCpu = std::wstring(val.begin(), val.end());
    }
    if (std::regex_search(content, match, std::regex("<Vmdksize>([^<]+)</Vmdksize>"))) {
        std::string val = match[1].str();
        config.vmDiskSize = std::wstring(val.begin(), val.end());
    }
    if (std::regex_search(content, match, std::regex("<Accel>([^<]+)</Accel>"))) {
        std::string val = match[1].str();
        config.accel = std::wstring(val.begin(), val.end());
    }
    if (std::regex_search(content, match, std::regex("<QmpPort>(\d+)</QmpPort>"))) {
        config.qmpPort = std::stoi(match[1].str());
    }
    if (std::regex_search(content, match, std::regex("<Proxy>([\s\S]*?)</Proxy>"))) {
        std::string proxy = match[1].str();
        std::smatch pm;
        if (std::regex_search(proxy, pm, std::regex("<Enabled>true</Enabled>"))) config.proxyEnabled = true;
        if (std::regex_search(proxy, pm, std::regex("<Scheme>([^<]+)</Scheme>"))) {
            std::string v = pm[1].str(); config.proxyScheme = std::wstring(v.begin(), v.end());
        }
        if (std::regex_search(proxy, pm, std::regex("<Host>([^<]+)</Host>"))) {
            std::string v = pm[1].str(); config.proxyHost = std::wstring(v.begin(), v.end());
        }
        if (std::regex_search(proxy, pm, std::regex("<Port>(\d+)</Port>"))) config.proxyPort = std::stoi(pm[1].str());
    }
}

std::wstring ResolveDataRoot(const std::wstring& appDir) {
    std::wstring env = GetEnvW(L"DOCKLESS_DATA_DIR");
    if (!env.empty()) return env;

    // Portable mode marker: keep all state next to the executable.
    if (FileExists(JoinPath(appDir, L"portable.mode"))) {
        return JoinPath(appDir, L"data");
    }

    std::wstring localAppData = GetEnvW(L"LOCALAPPDATA");
    if (!localAppData.empty()) {
        return JoinPath(localAppData, L"Dockless");
    }
    return JoinPath(appDir, L"data");
}

} // namespace

AppConfig AppConfig::Load(const std::wstring& appDir) {
    AppConfig config;
    config.appDir = appDir;
    config.dataRoot = ResolveDataRoot(appDir);

    EnsureDirectory(JoinPath(config.dataRoot, L"data\\vm"));
    EnsureDirectory(JoinPath(config.dataRoot, L"data\\disks"));
    EnsureDirectory(JoinPath(config.dataRoot, L"data\\logs"));
    EnsureDirectory(JoinPath(config.dataRoot, L"data\\state"));
    EnsureDirectory(JoinPath(config.dataRoot, L"config"));

    // 1. Built-in defaults are already in the struct.
    // 2. App-side default config next to the executable (install root or portable root).
    std::wstring appConfig = JoinPath(appDir, L"config.xml");
    if (FileExists(appConfig)) {
        ParseInto(config, ReadFileUtf8(appConfig));
    }

    // 3. Per-user config overrides the shipped defaults.
    std::wstring userConfig = JoinPath(config.dataRoot, L"config\\config.xml");
    if (!FileExists(userConfig) && FileExists(appConfig)) {
        CopyFileW(appConfig.c_str(), userConfig.c_str(), FALSE);
    }
    if (FileExists(userConfig)) {
        ParseInto(config, ReadFileUtf8(userConfig));
    }

    return config;
}

std::wstring AppConfig::DataPath(const std::wstring& relative) const {
    return JoinPath(dataRoot, relative);
}

std::wstring AppConfig::LogPath() const {
    return DataPath(L"data\\logs\\vm_log.txt");
}

std::wstring AppConfig::StatePath() const {
    return DataPath(L"data\\state");
}

std::wstring AppConfig::UserConfigPath() const {
    return DataPath(L"config\\config.xml");
}
