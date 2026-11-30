// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "profile_wire.h"
#include <array>
#include <utility>

namespace moonroad {
namespace {
using Field = std::string ConnectionParameters::*;
constexpr std::array<Field, 14> kFields = {{
    &ConnectionParameters::address, &ConnectionParameters::uuid,
    &ConnectionParameters::security, &ConnectionParameters::transport,
    &ConnectionParameters::flow, &ConnectionParameters::sni,
    &ConnectionParameters::fingerprint, &ConnectionParameters::public_key,
    &ConnectionParameters::short_id, &ConnectionParameters::spider_x,
    &ConnectionParameters::path, &ConnectionParameters::host,
    &ConnectionParameters::xhttp_mode, &ConnectionParameters::split_mode}};
constexpr std::array<std::uint32_t, 14> kFieldLimits = {{253, 36, 7, 5, 16, 253, 16, 43, 16, 2048, 2048, 253, 16, 7}};
class Reader {
 public:
  explicit Reader(std::string_view data) : data_(data) {}
  bool U32(std::uint32_t& value) {
    if (data_.size() < 4) return false;
    value = 0;
    for (unsigned i = 0; i < 4; ++i)
      value |= static_cast<std::uint32_t>(static_cast<unsigned char>(data_[i])) << (8U * i);
    data_.remove_prefix(4); return true;
  }
  bool String(std::string& value, std::uint32_t max) {
    std::uint32_t length = 0;
    if (!U32(length) || length > max || length > data_.size()) return false;
    const auto field = data_.substr(0, length);
    // Reject embedded NUL and control/non-ASCII bytes before semantic validation.
    for (const char c : field) if (c < 0x21 || c > 0x7e) return false;
    value.assign(field); data_.remove_prefix(length); return true;
  }
  bool List(std::vector<std::string>& values, std::uint32_t max_count, std::uint32_t max_length) {
    std::uint32_t count = 0;
    if (!U32(count) || count > max_count || count > data_.size() / 4) return false;
    values.reserve(count);
    for (std::uint32_t i = 0; i < count; ++i) {
      std::string item;
      if (!String(item, max_length)) return false;
      values.push_back(std::move(item));
    }
    return true;
  }
  bool Done() const { return data_.empty(); }
 private:
  std::string_view data_;
};
void PutU32(std::string& out, std::uint32_t value) {
  for (unsigned i = 0; i < 4; ++i) out.push_back(static_cast<char>((value >> (8U * i)) & 0xffU));
}
bool PutString(std::string& out, const std::string& s, std::uint32_t max) {
  if (s.size() > max || out.size() + 4 + s.size() > kProfileMaxMessage) return false;
  PutU32(out, static_cast<std::uint32_t>(s.size())); out += s; return true;
}
bool PutList(std::string& out, const std::vector<std::string>& items, std::uint32_t count, std::uint32_t max) {
  if (items.size() > count || out.size() + 4 > kProfileMaxMessage) return false;
  PutU32(out, static_cast<std::uint32_t>(items.size()));
  for (const auto& s : items) if (!PutString(out, s, max)) return false;
  return true;
}
}  // namespace
bool DecodeProfile(std::string_view request, ConnectionParameters& output) {
  output = {};
  if (request.size() > kProfileMaxMessage || !IsProfileRequest(request)) return false;
  Reader r(request.substr(kProfileMagic.size()));
  ConnectionParameters p;
  std::uint32_t port = 0;
  if (!r.U32(port)) return false;
  p.port = port;
  for (std::size_t i = 0; i < kFields.size(); ++i)
    if (!r.String(p.*kFields[i], kFieldLimits[i])) return false;
  if (!r.List(p.alpn, 8, 64) || !r.List(p.addresses, 10000, 49) ||
      !r.List(p.domains, 10000, 253) || !r.Done()) return false;
  output = std::move(p); return true;
}
std::string EncodeProfile(const ConnectionParameters& p) {
  std::string out(kProfileMagic);
  PutU32(out, p.port);
  for (std::size_t i = 0; i < kFields.size(); ++i)
    if (!PutString(out, p.*kFields[i], kFieldLimits[i])) return {};
  if (!PutList(out, p.alpn, 8, 64) || !PutList(out, p.addresses, 10000, 49) ||
      !PutList(out, p.domains, 10000, 253)) return {};
  return out;
}
}  // namespace moonroad
