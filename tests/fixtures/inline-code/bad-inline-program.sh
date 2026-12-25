#!/usr/bin/env bash
value="$(python3 -I -c 'print(1)')"
python3 -W ignore -c 'print(1)'
"${PY}" -c 'print(1)'
perl -e 'print 1'
perl -0777 -pe 's/a/b/' file
ruby -e 'puts 1'
node -e '1'
node --eval '1'
user="$(printf '%s' "${vars}" | python3 -c 'print(1)')"
