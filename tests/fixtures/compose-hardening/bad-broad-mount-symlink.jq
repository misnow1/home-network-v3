"/srv/docker/app/link" as $source | "/etc" as $real | (.containers[] | select(.service == "web")).mounts += [{type: "bind", source: $source, real_source: $real}]
