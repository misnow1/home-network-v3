#!/usr/bin/env bash
# Succeed if the TCP port answers. Usage: tcp_probe.sh <host> <port>
exec 3<>"/dev/tcp/$1/$2"
