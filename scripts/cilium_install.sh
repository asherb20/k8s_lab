#!/bin/bash

VER=$(curl -s https://raw.githubusercontent.com/cilium/cilium-cli/main/stable.txt)
ARCH=$(dpkg --print-architecture)
curl -LO "https://github.com/cilium/cilium-cli/releases/download/${VER}/cilium-linux-${ARCH}.tar.gz"
sudo tar -C /usr/local/bin -xzvf "cilium-linux-${ARCH}.tar.gz"
rm "cilium-linux-${ARCH}.tar.gz"