#pragma once

#include "../docker/DockerClient.h"
#include "QmpClient.h"
#include <map>
#include <mutex>
#include <string>

// Keeps QEMU user-mode hostfwd rules in sync with the ports published by
// running Podman containers.
//
//   Windows 127.0.0.1:<hostPort>
//     -> QEMU user-net hostfwd
//     -> guest :<hostPort>  (Podman publishes there)
//     -> container :<containerPort>
//
// The QEMU monitor is only ever reachable on 127.0.0.1 (see start_vm.bat),
// so container ports are never exposed to the LAN.
class PortForwarder {
public:
    PortForwarder(const std::string& qmpHost, int qmpPort, const std::wstring& stateDir);
    ~PortForwarder();

    // Idempotent: adds missing rules, removes stale ones. Safe to call
    // every few seconds from a background thread.
    void Reconcile(const std::vector<DockerPortBinding>& bindings);

private:
    struct Rule {
        std::string proto;
        int hostPort = 0;
        int guestPort = 0;
        std::string containerId;
    };

    static std::string Key(const std::string& proto, int hostPort);
    void Log(const std::string& message);
    void SaveState();

    QmpClient m_qmp;
    std::map<std::string, Rule> m_active;
    std::wstring m_stateDir;
    std::mutex m_mutex;
    bool m_connectWarned = false;
};
