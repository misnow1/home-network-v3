"/srv/docker/app-other" as $source | $source as $real | (.containers[] | select(.service == "web")).mounts += [{type: "bind", source: $source, real_source: $real}]
