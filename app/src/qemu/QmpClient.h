#pragma once

#include <string>
#include <winsock2.h>

// Minimal QMP (QEMU Machine Protocol) client over TCP.
// Used for two things:
//   1. hostfwd_add / hostfwd_remove for dynamic container port forwarding
//   2. system_powerdown for a graceful guest shutdown
// The QMP listener is always bound to 127.0.0.1 by start_vm.bat.
class QmpClient {
public:
    QmpClient(const std::string& host, int port);
    ~QmpClient();

    bool Connect();
    void Disconnect();
    bool IsConnected() const { return m_connected; }

    bool HostfwdAdd(const std::string& netdev, const std::string& proto,
                    int hostPort, int guestPort, std::string& error);
    bool HostfwdRemove(const std::string& netdev, const std::string& proto,
                       int hostPort, std::string& error);
    bool SystemPowerdown(std::string& error);
    bool Quit(std::string& error);

private:
    bool SendJson(const std::string& payload, std::string& response, std::string& error);
    bool ReadLine(std::string& line, std::string& error);
    bool HumanMonitor(const std::string& command, std::string& output, std::string& error);

    std::string m_host;
    int m_port;
    SOCKET m_sock;
    bool m_connected;
    bool m_capabilitiesDone;
    int m_nextId = 0;
};
