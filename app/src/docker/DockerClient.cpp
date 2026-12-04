#include "DockerClient.h"
#include "../third_party/json.hpp"
#include "../third_party/httplib.h"
#include <iostream>
#include <fstream>
#include <windows.h>

#include <unordered_map>

using json = nlohmann::json;

void DebugLog(const std::string& msg) {
    std::ofstream ofs("docker_debug.txt", std::ios::app);
    ofs << msg << std::endl;
}

static std::string WideToUtf8(const std::wstring& wstr) {
    if (wstr.empty()) return "";
    int size = WideCharToMultiByte(CP_UTF8, 0, wstr.c_str(), -1, nullptr, 0, nullptr, nullptr);
    std::string str(size - 1, 0);
    WideCharToMultiByte(CP_UTF8, 0, wstr.c_str(), -1, &str[0], size, nullptr, nullptr);
    return str;
}

// Podman's Docker-compatibility layer is documented as Docker Engine API v1.40.
// Pinning the version keeps behavior deterministic.
static const char* kApiVersion = "/v1.40";

static std::string BuildUrl(const std::string& path) {
    return std::string(kApiVersion) + path;
}

DockerClient::DockerClient(const std::wstring& endpoint, int port)
    : m_endpoint(endpoint), m_port(port) {
}

DockerClient::~DockerClient() {
}

bool DockerClient::Connect() {
    std::string host = WideToUtf8(m_endpoint);

    DebugLog("Connecting to host: " + host + " port: " + std::to_string(m_port));

    m_client = std::make_unique<httplib::Client>(host, m_port);
    m_client->set_connection_timeout(5, 0);
    m_client->set_read_timeout(5, 0);
    m_client->set_write_timeout(5, 0);
    m_client->set_follow_location(false);

    auto res = m_client->Get(BuildUrl("/_ping"));
    if (res) {
        DebugLog("Connect test OK - status: " + std::to_string(res->status));
        return true;
    }

    DebugLog("Connect test FAILED, retrying with URL-style client");
    std::string url = "http://" + host + ":" + std::to_string(m_port);
    m_client = std::make_unique<httplib::Client>(url);
    m_client->set_connection_timeout(5, 0);
    m_client->set_read_timeout(5, 0);
    m_client->set_write_timeout(5, 0);

    res = m_client->Get(BuildUrl("/_ping"));
    if (res) {
        DebugLog("Retry OK - status: " + std::to_string(res->status));
        return true;
    }
    DebugLog("Retry FAILED - error: " + std::to_string(static_cast<int>(res.error())));
    return false;
}

bool DockerClient::Ping() {
    if (!m_client) return false;

    auto res = m_client->Get(BuildUrl("/_ping"));
    if (res) {
        DebugLog("Ping status: " + std::to_string(res->status) + " body: " + res->body);
        return res->status == 200;
    }
    DebugLog("Ping failed with httplib error: " + std::to_string(static_cast<int>(res.error())));
    return false;
}

std::vector<DockerContainer> DockerClient::GetContainers() {
    std::vector<DockerContainer> containers;
    if (!m_client) {
        DebugLog("m_client is null");
        return containers;
    }

    // Build a map of Image ID -> Tag from /images/json
    std::unordered_map<std::string, std::string> imageIdToTag;
    auto imgRes = m_client->Get(BuildUrl("/images/json"));
    if (imgRes && imgRes->status == 200) {
        try {
            auto imgJ = json::parse(imgRes->body);
            if (imgJ.is_array()) {
                for (const auto& img : imgJ) {
                    std::string imgId = img.value("Id", "");
                    if (img.contains("RepoTags") && img["RepoTags"].is_array() && !img["RepoTags"].empty()) {
                        std::string firstTag = img["RepoTags"][0].get<std::string>();
                        if (firstTag != "<none>:<none>") {
                            imageIdToTag[imgId] = firstTag;
                        }
                    }
                }
            }
        } catch (...) {}
    }

    auto res = m_client->Get(BuildUrl("/containers/json?all=true"));

    if (res) {
        DebugLog("Status code: " + std::to_string(res->status));
        if (res->status == 200) {
            try {
                auto j = json::parse(res->body);
                if (j.is_array()) {
                    DebugLog("Parsed JSON array with size: " + std::to_string(j.size()));
                    for (const auto& item : j) {
                        DockerContainer container;
                        container.id = item.value("Id", "");
                        if (container.id.length() > 12) {
                            container.id = container.id.substr(0, 12);
                        }

                        if (item.contains("Names") && item["Names"].is_array() && !item["Names"].empty()) {
                            container.name = item["Names"][0].get<std::string>();
                            if (!container.name.empty() && container.name[0] == '/') {
                                container.name = container.name.substr(1);
                            }
                        }

                        std::string imageId = item.value("ImageID", "");
                        std::string imgName = item.value("Image", "");

                        if ((imgName.find("sha256:") == 0 || imgName.find(":") == std::string::npos) && imageIdToTag.count(imageId)) {
                            container.image = imageIdToTag[imageId];
                        } else {
                            container.image = imgName;
                        }

                        container.state = item.value("State", "");
                        container.status = item.value("Status", "");

                        if (item.contains("Ports") && item["Ports"].is_array()) {
                            std::vector<std::string> portStrings;
                            for (const auto& p : item["Ports"]) {
                                int privatePort = p.value("PrivatePort", 0);
                                int publicPort = p.value("PublicPort", 0);
                                std::string type = p.value("Type", "tcp");
                                if (publicPort != 0) {
                                    portStrings.push_back(std::to_string(publicPort) + "->" + std::to_string(privatePort) + "/" + type);
                                } else if (privatePort != 0) {
                                    portStrings.push_back(std::to_string(privatePort) + "/" + type);
                                }
                            }
                            std::string portsCombined;
                            for (size_t i = 0; i < portStrings.size(); ++i) {
                                if (i > 0) portsCombined += ", ";
                                portsCombined += portStrings[i];
                            }
                            container.ports = portsCombined.empty() ? "-" : portsCombined;
                        } else {
                            container.ports = "-";
                        }

                        containers.push_back(container);
                    }
                } else {
                    DebugLog("Response is not a JSON array.");
                }
            } catch (const json::exception& e) {
                DebugLog(std::string("JSON parse error: ") + e.what());
            }
        } else {
            DebugLog("HTTP error: " + std::to_string(res->status));
        }
    } else {
        DebugLog("HTTP request failed. httplib error code: " + std::to_string(static_cast<int>(res.error())));
    }

    return containers;
}

// Collect published ports from every container. Used by the QEMU
// port-forward reconciler: guest host ports reported here need a
// matching Windows 127.0.0.1 hostfwd rule.
std::vector<DockerPortBinding> DockerClient::GetPortBindings() {
    std::vector<DockerPortBinding> bindings;
    if (!m_client) return bindings;

    auto res = m_client->Get(BuildUrl("/containers/json?all=true"));
    if (!res || res->status != 200) return bindings;

    try {
        auto j = json::parse(res->body);
        if (!j.is_array()) return bindings;
        for (const auto& item : j) {
            std::string id = item.value("Id", "");
            std::string state = item.value("State", "");
            if (id.empty() || state != "running") continue;
            if (!item.contains("Ports") || !item["Ports"].is_array()) continue;
            for (const auto& p : item["Ports"]) {
                DockerPortBinding b;
                b.containerId = id;
                b.hostPort = p.value("PublicPort", 0);
                b.containerPort = p.value("PrivatePort", 0);
                b.protocol = p.value("Type", "tcp");
                if (b.hostPort != 0 && b.containerPort != 0) {
                    bindings.push_back(b);
                }
            }
        }
    } catch (...) {}

    return bindings;
}

bool DockerClient::StopContainer(const std::string& id) {
    if (!m_client) return false;
    auto res = m_client->Post(BuildUrl("/containers/" + id + "/stop"));
    return res && (res->status == 204 || res->status == 304 || res->status == 200);
}

bool DockerClient::StartContainer(const std::string& id) {
    if (!m_client) return false;
    auto res = m_client->Post(BuildUrl("/containers/" + id + "/start"));
    return res && (res->status == 204 || res->status == 304 || res->status == 200);
}

bool DockerClient::RestartContainer(const std::string& id) {
    if (!m_client) return false;
    auto res = m_client->Post(BuildUrl("/containers/" + id + "/restart"));
    return res && (res->status == 204 || res->status == 200);
}

bool DockerClient::DeleteContainer(const std::string& id) {
    if (!m_client) return false;
    // v=true to remove anonymous volumes, force=true to stop and remove.
    auto res = m_client->Delete(BuildUrl("/containers/" + id + "?v=true&force=true"));
    return res && (res->status == 204 || res->status == 200);
}

bool DockerClient::ToggleAutostart(const std::string& id, bool enable) {
    if (!m_client) return false;
    json body = {
        {"RestartPolicy", {
            {"Name", enable ? "always" : "no"}
        }}
    };

    // Docker-compatible endpoint first.
    auto res = m_client->Post(BuildUrl("/containers/" + id + "/update"), body.dump(), "application/json");
    if (res && res->status == 200) return true;

    DebugLog("Docker-compatible container update failed (status " +
             std::to_string(res ? res->status : 0) + "), trying Podman libpod endpoint");

    // Podman's libpod endpoint accepts restart policy updates even when the
    // compatibility shim does not expose them.
    auto libpod = m_client->Post("/libpod/containers/" + id + "/update", body.dump(), "application/json");
    if (libpod && (libpod->status == 200 || libpod->status == 204)) return true;

    DebugLog(std::string("ToggleAutostart failed. compat=") +
             (res ? res->body : "no response") +
             " libpod=" + (libpod ? libpod->body : "no response"));
    return false;
}

std::vector<DockerImage> DockerClient::GetImages() {
    std::vector<DockerImage> images;
    if (!m_client) return images;

    auto res = m_client->Get(BuildUrl("/images/json"));
    if (res && res->status == 200) {
        try {
            auto j = json::parse(res->body);
            if (j.is_array()) {
                for (const auto& item : j) {
                    DockerImage img;
                    img.id = item.value("Id", "");

                    // Format short ID
                    if (img.id.rfind("sha256:", 0) == 0 && img.id.length() > 19) {
                        img.id = img.id.substr(7, 12);
                    } else if (img.id.length() > 12) {
                        img.id = img.id.substr(0, 12);
                    }

                    if (item.contains("RepoTags") && item["RepoTags"].is_array()) {
                        for (const auto& tag : item["RepoTags"]) {
                            img.repoTags.push_back(tag.get<std::string>());
                        }
                    }

                    img.created = item.value("Created", 0LL);
                    img.size = item.value("Size", 0LL);

                    double sizeInMb = img.size / 1024.0 / 1024.0;
                    char sizeBuf[64];
                    sprintf_s(sizeBuf, "%.2f MB", sizeInMb);
                    img.displaySize = sizeBuf;

                    if (!img.repoTags.empty() && img.repoTags[0] != "<none>:<none>") {
                        std::string firstTag = img.repoTags[0];
                        size_t colonPos = firstTag.find_last_of(':');
                        if (colonPos != std::string::npos) {
                            img.repository = firstTag.substr(0, colonPos);
                            img.tag = firstTag.substr(colonPos + 1);
                        } else {
                            img.repository = firstTag;
                            img.tag = "<none>";
                        }
                    } else {
                        img.repository = "<none>";
                        img.tag = "<none>";
                    }

                    images.push_back(img);
                }
            }
        } catch (...) {}
    }
    return images;
}

static std::string UrlEncode(const std::string& value) {
    static const char* hex = "0123456789ABCDEF";
    std::string out;
    for (unsigned char c : value) {
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
            c == '-' || c == '_' || c == '.' || c == '~') {
            out.push_back(static_cast<char>(c));
        } else {
            out.push_back('%');
            out.push_back(hex[c >> 4]);
            out.push_back(hex[c & 0x0F]);
        }
    }
    return out;
}

bool DockerClient::PullImage(const std::string& imageName) {
    if (!m_client) return false;

    // Split "registry:5000/name:tag" correctly (colon before a slash is a
    // registry port, not a tag separator).
    std::string image = imageName;
    std::string tag = "latest";
    size_t slash = image.find_last_of('/');
    size_t colon = image.find_last_of(':');
    if (colon != std::string::npos && (slash == std::string::npos || colon > slash)) {
        tag = image.substr(colon + 1);
        image = image.substr(0, colon);
    }

    std::string path = "/images/create?fromImage=" + UrlEncode(image) + "&tag=" + UrlEncode(tag);
    // Image pulls can take minutes; the default 5s read timeout is for
    // status/list calls. Restore it afterwards.
    m_client->set_read_timeout(300, 0);
    auto res = m_client->Post(BuildUrl(path));
    m_client->set_read_timeout(5, 0);
    if (!res) {
        DebugLog("PullImage failed: no response");
        return false;
    }
    DebugLog("PullImage status: " + std::to_string(res->status));
    return res->status == 200;
}

bool DockerClient::DeleteImage(const std::string& id, bool force) {
    if (!m_client) return false;
    std::string path = "/images/" + id + (force ? "?force=true" : "?force=false");
    auto res = m_client->Delete(BuildUrl(path));
    return res && (res->status == 200);
}

bool DockerClient::RunImage(const std::string& imageName,
                              const std::string& containerName,
                              const std::string& portRouting,
                              const std::string& volumeMapping,
                              const std::string& envVars,
                              bool autostart) {
    if (!m_client) return false;

    std::string path = "/containers/create";
    if (!containerName.empty()) {
        path += "?name=" + UrlEncode(containerName);
    }

    json body = { {"Image", imageName} };
    body["HostConfig"] = json::object();

    // Parse port routing "8080:80" or "8080:80/udp".
    if (!portRouting.empty()) {
        size_t colonPos = portRouting.find(':');
        if (colonPos != std::string::npos) {
            std::string hostPort = portRouting.substr(0, colonPos);
            std::string containerPort = portRouting.substr(colonPos + 1);
            if (containerPort.find('/') == std::string::npos) {
                containerPort += "/tcp";
            }
            body["HostConfig"]["PortBindings"] = {
                {containerPort, json::array({{{"HostPort", hostPort}}})}
            };
            body["ExposedPorts"] = {
                {containerPort, json::object()}
            };
        }
    }

    if (!volumeMapping.empty()) {
        body["HostConfig"]["Binds"] = json::array({ volumeMapping });
    }

    if (!envVars.empty()) {
        std::vector<std::string> envs;
        std::string current;
        for (char c : envVars) {
            if (c == ',') {
                if (!current.empty()) envs.push_back(current);
                current.clear();
            } else {
                current.push_back(c);
            }
        }
        if (!current.empty()) envs.push_back(current);
        body["Env"] = envs;
    }

    body["HostConfig"]["RestartPolicy"] = {
        {"Name", autostart ? "always" : "no"}
    };

    auto res = m_client->Post(BuildUrl(path), body.dump(), "application/json");
    if (res && (res->status == 201 || res->status == 200)) {
        try {
            auto j = json::parse(res->body);
            std::string newId = j.value("Id", "");
            if (!newId.empty()) {
                auto startRes = m_client->Post(BuildUrl("/containers/" + newId + "/start"));
                return startRes && (startRes->status == 204 || startRes->status == 200);
            }
        } catch (...) {}
    }
    if (res) DebugLog("RunImage failed status: " + std::to_string(res->status) + " body: " + res->body);
    return false;
}

bool DockerClient::GetContainerLogs(const std::string& id, std::string& output, int tail) {
    if (!m_client) return false;
    std::string path = "/containers/" + id + "/logs?stdout=1&stderr=1&tail=" + std::to_string(tail);
    auto res = m_client->Get(BuildUrl(path));
    if (res && res->status == 200) {
        output = res->body;
        return true;
    }
    if (res) DebugLog("GetContainerLogs status: " + std::to_string(res->status));
    return false;
}

std::vector<DockerVolume> DockerClient::GetVolumes() {
    std::vector<DockerVolume> volumes;
    if (!m_client) return volumes;

    auto res = m_client->Get(BuildUrl("/volumes"));
    if (res && res->status == 200) {
        try {
            auto j = json::parse(res->body);
            if (j.contains("Volumes") && j["Volumes"].is_array()) {
                for (const auto& item : j["Volumes"]) {
                    DockerVolume vol;
                    vol.name = item.value("Name", "");
                    vol.driver = item.value("Driver", "");
                    vol.mountpoint = item.value("Mountpoint", "");
                    vol.createdAt = item.value("CreatedAt", "");
                    volumes.push_back(vol);
                }
            }
        } catch (...) {}
    }
    return volumes;
}

bool DockerClient::CreateVolume(const std::string& name) {
    if (!m_client) return false;
    json body = { {"Name", name} };
    auto res = m_client->Post(BuildUrl("/volumes/create"), body.dump(), "application/json");
    return res && (res->status == 201 || res->status == 200);
}

bool DockerClient::DeleteVolume(const std::string& name) {
    if (!m_client) return false;
    auto res = m_client->Delete(BuildUrl("/volumes/" + name + "?force=true"));
    return res && (res->status == 204 || res->status == 200);
}

std::vector<DockerNetwork> DockerClient::GetNetworks() {
    std::vector<DockerNetwork> networks;
    if (!m_client) return networks;

    auto res = m_client->Get(BuildUrl("/networks"));
    if (res && res->status == 200) {
        try {
            auto j = json::parse(res->body);
            if (j.is_array()) {
                for (const auto& item : j) {
                    DockerNetwork net;
                    net.id = item.value("Id", "");
                    if (net.id.length() > 12) net.id = net.id.substr(0, 12);
                    net.name = item.value("Name", "");
                    net.driver = item.value("Driver", "");
                    net.scope = item.value("Scope", "");
                    networks.push_back(net);
                }
            }
        } catch (...) {}
    }
    return networks;
}

bool DockerClient::CreateNetwork(const std::string& name, const std::string& driver) {
    if (!m_client) return false;
    json body = { {"Name", name}, {"Driver", driver} };
    auto res = m_client->Post(BuildUrl("/networks/create"), body.dump(), "application/json");
    return res && (res->status == 201 || res->status == 200);
}

bool DockerClient::DeleteNetwork(const std::string& id) {
    if (!m_client) return false;
    auto res = m_client->Delete(BuildUrl("/networks/" + id));
    return res && (res->status == 204 || res->status == 200);
}
