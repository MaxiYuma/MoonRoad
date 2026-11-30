// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
#include "protocol.h"
using moonroad::Reply;
static_assert(Reply("HELLO 1\n") == "OK HELLO 1\n");
static_assert(Reply("STATUS 1\n") == "OK STATUS 1 RUNNING\n");
static_assert(Reply("CONNECT 1\n") == "ERR REQUEST\n");
static_assert(Reply("HELLO 2\n") == "ERR REQUEST\n");
static_assert(Reply("HELLO\n") == "ERR FORMAT\n");
static_assert(Reply("hello 1\n") == "ERR REQUEST\n");
static_assert(Reply("HELLO 1\r\n") == "ERR REQUEST\n");
static_assert(Reply("HELLO 1\nSTATUS 1\n") == "ERR REQUEST\n");
static_assert(Reply(std::string_view("HELLO 1\n\0", 9)) == "ERR REQUEST\n");
static_assert(Reply("") == "ERR REQUEST\n");
int main() { return 0; }
