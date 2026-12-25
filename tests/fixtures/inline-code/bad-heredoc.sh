#!/usr/bin/env bash
python3 - <<EOF
body
EOF
cat x; python3 - <<EOF
body
EOF
cat <<EOF | bash
body
EOF
cat <<EOF | /bin/bash
body
EOF
cat <<EOF | sudo -u root bash
body
EOF
cat <<EOF | ssh host bash
body
EOF
cat <<EOF | env A=1 python3
body
EOF
eval "$(cat <<EOF
body
EOF
cat <<EOF |
body
EOF
ssh host <<EOF
body
EOF
