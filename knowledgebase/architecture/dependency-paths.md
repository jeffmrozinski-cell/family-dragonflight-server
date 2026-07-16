---
title: Dependency Paths
type: architecture
status: current
related:
  - Build Worldserver
tickets:
  - B0002
---

# Dependency Paths

## Boost

```text
BOOST_ROOT=C:/local/boost_1_84_0
Boost_DIR=C:/local/boost_1_84_0/lib64-msvc-14.3/cmake/Boost-1.84.0
```

## MySQL

```text
MYSQL_ROOT_DIR=C:/tools/mysql/current
MYSQL_INCLUDE_DIR=C:/tools/mysql/current/include
MYSQL_LIBRARY=C:/tools/mysql/current/lib/libmysql.lib
MYSQL_EXECUTABLE=C:/tools/mysql/current/bin/mysql.exe
```

## OpenSSL

```text
OPENSSL_ROOT_DIR=C:/libs/openssl-3
```

The CMake warning that the Boost toolset is unknown did not block the verified build.
