(.containers[] | select(.service == "cache")) as $cache
| .containers += [$cache + {project: "media", image: "valkey/valkey:9.0.2-alpine",
    processes: [$cache.processes[0] + {pid: 60, uid: [3000, 3000, 3000, 3000], gid: [3000, 3000, 3000, 3000], groups: [3000]}]}]
