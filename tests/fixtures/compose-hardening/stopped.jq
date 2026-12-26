.containers |= map(select(.project != "media"))
| (.containers[] | select(.service == "cache")) |= . + {running: false, processes: []}
| .paths["/srv/docker/app/absent-is-reported"] = null
