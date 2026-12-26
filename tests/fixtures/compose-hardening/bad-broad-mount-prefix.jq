(.containers[] | select(.service == "web")).mounts += [{type: "bind", real_source: "/srv/docker/app-other"}]
