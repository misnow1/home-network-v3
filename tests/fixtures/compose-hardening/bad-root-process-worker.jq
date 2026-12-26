def proc($pid; $ppid; $name; $args): {pid: $pid, ppid: $ppid, name: $name, uid: [0, 0, 0, 0], gid: [0, 0, 0, 0], groups: [0], args: $args};
(.containers[] | select(.service == "server")).processes += [proc(42; 40; "httpd"; "httpd -DFOREGROUND")]
