#!/bin/bash
# 一键恢复 Linux 出包工具链（VM 偶尔会把 /usr、/tmp 还原，这里全部重装到持久目录）
set -e
SHIM=/home/user/build_shim
LD=$SHIM/ld64

sudo sed -i 's|http://archive.ubuntu.com/ubuntu|https://mirrors.aliyun.com/ubuntu|g; s|http://security.ubuntu.com/ubuntu|https://mirrors.aliyun.com/ubuntu|g' /etc/apt/sources.list
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq clang-15 libblocksruntime-dev uuid-dev >/dev/null

sudo mkdir -p /usr/include/dispatch
sudo tee /usr/include/dispatch/dispatch.h >/dev/null <<'EOF'
#ifndef __DISPATCH_COMPAT_DISPATCH_H__
#define __DISPATCH_COMPAT_DISPATCH_H__
#include <stddef.h>
typedef void* dispatch_queue_t;
typedef void* dispatch_queue_attr_t;
typedef void* dispatch_queue_global_t;
typedef void* dispatch_group_t;
typedef long dispatch_once_t;
typedef void* dispatch_object_t;
#define DISPATCH_APPLY_AUTO ((dispatch_queue_t)0)
#define DISPATCH_QUEUE_SERIAL ((dispatch_queue_attr_t)0)
#define DISPATCH_QUEUE_CONCURRENT ((dispatch_queue_attr_t)0)
#define DISPATCH_QUEUE_PRIORITY_HIGH 2
#define DISPATCH_QUEUE_PRIORITY_DEFAULT 0
#define DISPATCH_TIME_FOREVER (~0ull)
static inline void dispatch_apply(size_t n, dispatch_queue_t q, void (^fn)(size_t)) { (void)q; for (size_t i = 0; i < n; i++) fn(i); }
static inline dispatch_queue_t dispatch_get_global_queue(long p, unsigned long f) { (void)p; (void)f; return 0; }
static inline dispatch_group_t dispatch_group_create(void) { return 0; }
static inline void dispatch_group_async(dispatch_group_t g, dispatch_queue_t q, void (^fn)(void)) { (void)g; (void)q; fn(); }
static inline void dispatch_group_wait(dispatch_group_t g, unsigned long long t) { (void)g; (void)t; }
static inline void dispatch_once(dispatch_once_t* pred, void (^fn)(void)) { if (!*pred) { *pred = 1; fn(); } }
static inline dispatch_queue_t dispatch_queue_create(const char* l, dispatch_queue_attr_t a) { (void)l; (void)a; return 0; }
static inline void dispatch_async(dispatch_queue_t q, void (^fn)(void)) { (void)q; fn(); }
static inline void dispatch_sync(dispatch_queue_t q, void (^fn)(void)) { (void)q; fn(); }
static inline void dispatch_release(void* o) { (void)o; }
static inline void dispatch_retain(void* o) { (void)o; }
#endif
EOF

sudo mkdir -p /usr/local/lib
sudo cp $SHIM/libdispatch.so /usr/local/lib/libdispatch.so
sudo ldconfig

if [ ! -x /usr/local/bin/ldid ]; then
  sudo curl -sL https://github.com/ProcursusTeam/ldid/releases/latest/download/ldid_linux_x86_64 -o /usr/local/bin/ldid
  sudo chmod +x /usr/local/bin/ldid
fi

if [ ! -x $LD ]; then
  rm -rf /tmp/cctools
  git clone --depth 1 https://github.com/tpoechtrager/cctools-port.git /tmp/cctools
  CC=clang-15 CXX=clang++-15 bash -c 'cd /tmp/cctools/cctools && ./configure --target=x86_64-apple-darwin11' >/tmp/cc_conf.log 2>&1 || { tail -20 /tmp/cc_conf.log; exit 1; }
  for mk in $(find /tmp/cctools/cctools -name Makefile); do
    sed -i "s|^CFLAGS = |CFLAGS = -include $SHIM/dispatch_shim.h |; s|^CXXFLAGS = |CXXFLAGS = -include $SHIM/dispatch_shim.h |" $mk
  done
  make -C /tmp/cctools/cctools -j$(nproc) > /tmp/cc_make.log 2>&1 || { grep -n "error:" /tmp/cc_make.log | head; exit 1; }
  cp /tmp/cctools/cctools/ld64/src/ld/ld $LD
fi

$LD -v | head -2
