// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <cstdint>
#include <string>
#include <string_view>
#include <initializer_list>
namespace moonroad {
inline constexpr bool VirtualWideRouteBlocks(bool is_default, bool metric_known,
    std::uint64_t metric, bool physical_known, std::uint64_t physical_metric) {
  return !is_default || !metric_known || !physical_known || metric <= physical_metric;
}
inline bool KnownVpnInterface(std::wstring text) {
  for (auto& c : text) if (c >= L'A' && c <= L'Z') c = static_cast<wchar_t>(c + L'a' - L'A');
  for (const auto* token : {L"happ", L"wintun", L"wireguard", L"amnezia", L"openvpn",
       L"tap-windows", L"ovpn-dco", L"hiddify", L"v2ray", L"sing-box", L"clash", L"mihomo",
       L"tailscale", L"zerotier", L"outline", L"fortinet", L"anyconnect", L"globalprotect"}) {
    if (text.find(token) != std::wstring::npos) return true;
  }
  auto word = [](wchar_t c) { return (c >= L'a' && c <= L'z') ||
      (c >= L'0' && c <= L'9') || c == L'_'; };
  for (auto pos = text.find(L"tun"); pos != std::wstring::npos; pos = text.find(L"tun", pos + 3)) {
    if ((!pos || !word(text[pos - 1])) && (pos + 3 == text.size() || !word(text[pos + 3]))) return true;
  }
  return false;
}
}
