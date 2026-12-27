#!/bin/bash
set -x

/usr/src/paperless/scripts/removepassword.py
/usr/src/paperless/scripts/remove-blank-pages.sh
