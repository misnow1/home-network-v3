(.containers[] | select(.service == "web")).mounts += [{type: "bind", real_source: "/data"}]
