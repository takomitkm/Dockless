#include "PortForwarder.h"
#include "../third_party/json.hpp"
#include <fstream>
#include <sstream>
#include <windows.h>

using json = nlohmann::json;

PortForwarder::PortForwarder(const std::string& qmpHost, int qmpPort, const std::wstring& stateDir)
    : m_qmp(qmpHost, qmpPort), m_stateDir(stateDir) {
}

PortForwarder::~PortForwarder() {
}

std::string PortForwarder::Key(const std::string& proto, int hostPort) {
    return proto + ":" + std::to_string(hostPort);
}

void PortForwarder::Log(const std::string& message) {
    std::wstring path = m_stateDir + L"\\portforward.log";
    std::ofstream ofs(path, std::ios::app);
    SYSTEMTIME st;
    GetLocalTime(&st);
    char ts[64];
    sprintf_s(ts, "%04d-%02d-%02d %02d:%02d:%02d ", st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond);
    ofs << ts << message << std::endl;
}

void PortForwarder::SaveState() {
    json state = json::array();
    for (const auto& kv : m_active) {
        const Rule& r = kv.second;
        state.push_back({
            {"proto", r.proto},
            {"hostPort", r.hostPort},
            {"guestPort", r.guestPort},
            {"containerId", r.containerId}
        });
    }
    std::wstring path = m_stateDir + L"\\portforward.json";
    std::ofstream ofs(path, std::ios::trunc);
    ofs << state.dump(2) << std::endl;
}

void PortForwarder::Reconcile(const std::vector<DockerPortBinding>& bindings) {
    std::lock_guard<std::mutex> lock(m_mutex);

    // A fresh QMP connection means QEMU was restarted: its dynamic rules
    // are gone, so forget what we previously tracked and re-add everything.
    if (!m_qmp.IsConnected()) {
        if (!m_qmp.Connect()) {
            if (!m_connectWarned) {
                Log("QMP not reachable yet; retrying on next reconcile");
                m_connectWarned = true;
            }
            return;
        }
        m_connectWarned = false;
        if (!m_active.empty()) {
            Log("QMP reconnected; clearing tracked rules for re-add");
            m_active.clear();
        }
    }

    // Desired rules: one per (protocol, host port), running containers only.
    std::map<std::string, Rule> desired;
    for (const auto& b : bindings) {
        Rule r;
        r.proto = b.protocol.empty() ? "tcp" : b.protocol;
        for (auto& ch : r.proto) ch = static_cast<char>(::tolower(static_cast<unsigned char>(ch)));
        r.hostPort = b.hostPort;
        r.guestPort = b.hostPort;  // Podman publishes the same port on the guest
        r.containerId = b.containerId;

        if (r.proto != "tcp" && r.proto != "udp") {
            Log("skip invalid protocol: " + r.proto);
            continue;
        }
        if (r.hostPort < 1 || r.hostPort > 65535 || r.guestPort < 1 || r.guestPort > 65535) {
            Log("skip invalid port: " + std::to_string(r.hostPort));
            continue;
        }
        // Same protocol + host port must be unique; first (oldest) wins and
        // the collision is logged for diagnostics.
        if (desired.count(Key(r.proto, r.hostPort))) {
            Log("duplicate hostfwd request for " + r.proto + ":" + std::to_string(r.hostPort));
            continue;
        }
        desired[Key(r.proto, r.hostPort)] = r;
    }

    // Add missing rules.
    for (const auto& kv : desired) {
        if (m_active.count(kv.first)) continue;
        const Rule& r = kv.second;
        std::string error;
        if (m_qmp.HostfwdAdd("net0", r.proto, r.hostPort, r.guestPort, error)) {
            m_active[kv.first] = r;
            Log("hostfwd_add " + r.proto + " 127.0.0.1:" + std::to_string(r.hostPort) +
                " -> :" + std::to_string(r.guestPort) + " ok");
        } else {
            Log("hostfwd_add " + r.proto + " 127.0.0.1:" + std::to_string(r.hostPort) +
                " failed: " + error);
        }
    }

    // Remove stale rules.
    for (auto it = m_active.begin(); it != m_active.end();) {
        if (!desired.count(it->first)) {
            const Rule& r = it->second;
            std::string error;
            if (m_qmp.HostfwdRemove("net0", r.proto, r.hostPort, error)) {
                Log("hostfwd_remove " + r.proto + " 127.0.0.1:" + std::to_string(r.hostPort) + " ok");
            } else {
                Log("hostfwd_remove " + r.proto + " 127.0.0.1:" + std::to_string(r.hostPort) + " failed: " + error);
            }
            it = m_active.erase(it);
        } else {
            ++it;
        }
    }

    SaveState();
}
