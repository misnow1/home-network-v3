(.containers[] | select(.service == "cache")).healthcheck = {present: true, jobs: []}
