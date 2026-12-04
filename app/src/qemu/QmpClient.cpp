#include "QmpClient.h"
#include "../third_party/json.hpp"
#include <sstream>
#include <cstring>

using json = nlohmann::json;

#pragma comment(lib, "ws2_32.lib")

QmpClient::QmpClient(const std::string& host, int port)
    : m_host(host), m_port(port), m_sock(INVALID_SOCKET), m_connected(false), m_capabilitiesDone(false) {
}

QmpClient::~QmpClient() {
    Disconnect();
}

bool QmpClient::Connect() {
    if (m_connected) return true;

    WSADATA wsaData;
    if (WSAStartup(MAKEWORD(2, 2), &wsaData) != 0) return false;

    m_sock = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (m_sock == INVALID_SOCKET) return false;

    DWORD timeoutMs = 3000;
    setsockopt(m_sock, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&timeoutMs), sizeof(timeoutMs));
    setsockopt(m_sock, SOL_SOCKET, SO_SNDTIMEO, reinterpret_cast<const char*>(&timeoutMs), sizeof(timeoutMs));

    sockaddr_in addr = {};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(static_cast<u_short>(m_port));
    addr.sin_addr.s_addr = inet_addr(m_host.c_str());

    if (connect(m_sock, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) == SOCKET_ERROR) {
        Disconnect();
        return false;
    }

    std::string line, error;
    if (!ReadLine(line, error)) {
        Disconnect();
        return false;
    }

    // QMP sends a greeting first: {"QMP": {"version": {...}, "capabilities": [...]}}
    if (line.find("\"QMP\"") == std::string::npos) {
        Disconnect();
        return false;
    }

    std::string response;
    if (!SendJson("{\"execute\":\"qmp_capabilities\"}", response, error)) {
        Disconnect();
        return false;
    }
    if (response.find("\"return\"") == std::string::npos) {
        Disconnect();
        return false;
    }

    m_connected = true;
    m_capabilitiesDone = true;
    return true;
}

void QmpClient::Disconnect() {
    if (m_sock != INVALID_SOCKET) {
        closesocket(m_sock);
        m_sock = INVALID_SOCKET;
    }
    m_connected = false;
    m_capabilitiesDone = false;
    WSACleanup();
}

bool QmpClient::ReadLine(std::string& line, std::string& error) {
    line.clear();
    char ch = 0;
    while (true) {
        int n = recv(m_sock, &ch, 1, 0);
        if (n <= 0) {
            error = "QMP read timeout/closed";
            return false;
        }
        if (ch == '\n') break;
        if (ch != '\r') line.push_back(ch);
        if (line.size() > 1024 * 1024) {
            error = "QMP line too long";
            return false;
        }
    }
    return true;
}

bool QmpClient::SendJson(const std::string& payload, std::string& response, std::string& error) {
    if (m_sock == INVALID_SOCKET) {
        error = "QMP not connected";
        return false;
    }

    // Add a request id so asynchronous QMP events can be skipped until the
    // matching response arrives. QMP may interleave events at any time.
    json request;
    try {
        request = json::parse(payload);
    } catch (...) {
        error = "QMP request serialization failed";
        return false;
    }
    int id = ++m_nextId;
    request["id"] = id;
    std::string data = request.dump() + "\n";

    // send() may accept fewer bytes than requested (partial send).
    size_t offset = 0;
    while (offset < data.size()) {
        int sent = send(m_sock, data.c_str() + offset, static_cast<int>(data.size() - offset), 0);
        if (sent <= 0) {
            error = "QMP send failed";
            Disconnect();
            return false;
        }
        offset += static_cast<size_t>(sent);
    }

    // Read lines until the response carrying our id; ignore events.
    for (;;) {
        std::string line;
        if (!ReadLine(line, error)) {
            Disconnect();
            return false;
        }
        try {
            auto j = json::parse(line);
            if (j.contains("event")) continue;
            if (j.contains("id") && j["id"].is_number_integer() && j["id"].get<int>() == id) {
                response = line;
                return true;
            }
        } catch (...) {
            // Ignore malformed/unsolicited lines; keep waiting for our id.
        }
    }
}

bool QmpClient::HumanMonitor(const std::string& command, std::string& output, std::string& error) {
    if (!m_connected && !Connect()) {
        error = "QMP connect failed";
        return false;
    }

    json request = {
        {"execute", "human-monitor-command"},
        {"arguments", {{"command-line", command}}}
    };

    std::string response;
    if (!SendJson(request.dump(), response, error)) return false;

    try {
        auto j = json::parse(response);
        if (j.contains("error")) {
            error = j["error"].value("desc", "QMP error");
            return false;
        }
        output = j.value("return", "");
        return true;
    } catch (...) {
        error = "QMP response parse error: " + response;
        return false;
    }
}

bool QmpClient::HostfwdAdd(const std::string& netdev, const std::string& proto,
                           int hostPort, int guestPort, std::string& error) {
    std::ostringstream cmd;
    cmd << "hostfwd_add " << netdev << " " << proto << ":127.0.0.1:" << hostPort
        << "-:" << guestPort;
    std::string output;
    if (!HumanMonitor(cmd.str(), output, error)) return false;
    if (output.find("Error") != std::string::npos ||
        output.find("could not") != std::string::npos ||
        output.find("Could not") != std::string::npos) {
        error = output;
        return false;
    }
    return true;
}

bool QmpClient::HostfwdRemove(const std::string& netdev, const std::string& proto,
                              int hostPort, std::string& error) {
    std::ostringstream cmd;
    cmd << "hostfwd_remove " << netdev << " " << proto << ":127.0.0.1:" << hostPort;
    std::string output;
    if (!HumanMonitor(cmd.str(), output, error)) return false;
    if (output.find("Error") != std::string::npos) {
        error = output;
        return false;
    }
    return true;
}

bool QmpClient::SystemPowerdown(std::string& error) {
    if (!m_connected && !Connect()) {
        error = "QMP connect failed";
        return false;
    }
    std::string response;
    if (!SendJson("{\"execute\":\"system_powerdown\"}", response, error)) return false;
    try {
        auto j = json::parse(response);
        if (j.contains("error")) {
            error = j["error"].value("desc", "QMP error");
            return false;
        }
        return j.contains("return");
    } catch (...) {
        error = "QMP powerdown parse error";
        return false;
    }
}

bool QmpClient::Quit(std::string& error) {
    if (!m_connected && !Connect()) {
        error = "QMP connect failed";
        return false;
    }
    std::string response;
    if (!SendJson("{\"execute\":\"quit\"}", response, error)) return false;
    return response.find("\"return\"") != std::string::npos;
}
