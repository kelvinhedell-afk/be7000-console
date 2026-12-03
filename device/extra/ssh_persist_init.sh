#!/bin/sh
PERSIST_DIR=/data/ssh_persist
DROPBEAR_DIR=/etc/dropbear
READY_MARKER=/tmp/ssh_persist.ready
LOG_FILE=/tmp/ssh_persist.log

restore_keys() {
    [ -s "$PERSIST_DIR/dropbear_rsa_host_key" ] || return 1
    [ -s "$PERSIST_DIR/authorized_keys" ] || return 1
    mkdir -p "$DROPBEAR_DIR" || return 1
    chmod 700 "$PERSIST_DIR" "$DROPBEAR_DIR"
    chmod 600 \
        "$PERSIST_DIR/dropbear_rsa_host_key" \
        "$PERSIST_DIR/authorized_keys"
    rm -f \
        "$DROPBEAR_DIR/dropbear_rsa_host_key" \
        "$DROPBEAR_DIR/authorized_keys"
    ln -s \
        "$PERSIST_DIR/dropbear_rsa_host_key" \
        "$DROPBEAR_DIR/dropbear_rsa_host_key"
    ln -s \
        "$PERSIST_DIR/authorized_keys" \
        "$DROPBEAR_DIR/authorized_keys"
}

enable_ssh_flag() {
    if [ "$(nvram get ssh_en 2>/dev/null)" != "1" ]; then
        nvram set ssh_en=1
        nvram commit
    fi
}

dropbear_is_ready() {
    pidof dropbear >/dev/null 2>&1 &&
        netstat -ntl 2>/dev/null | grep -q ':22 '
}

start_persistent_dropbear() {
    restore_keys || {
        echo "persistent SSH keys are missing" >"$LOG_FILE"
        return 1
    }
    enable_ssh_flag
    if [ -f "$READY_MARKER" ] && dropbear_is_ready; then
        return 0
    fi
    # 部分小米固件仅在 debug channel 下允许启动 Dropbear。
    sed -i 's/channel=.*/channel="debug"/g' \
        /etc/init.d/dropbear 2>/dev/null
    /etc/init.d/dropbear restart >"$LOG_FILE" 2>&1
    attempt=0
    while [ "$attempt" -lt 10 ]; do
        if dropbear_is_ready; then
            touch "$READY_MARKER"
            return 0
        fi
        attempt=$((attempt + 1))
        sleep 1
    done
    echo "Dropbear did not become ready" >>"$LOG_FILE"
    return 1
}

start_persistent_dropbear
