(.containers[] | select(.service == "cache")) |= . + {cap_add: ["CAP_CHOWN"], healthcheck: {present: false, jobs: []}}
| (.containers[] | select(.service == "web")) |= . + {image: "example/web:latest", publish_all: true}
| .directories += ["leftover"]
