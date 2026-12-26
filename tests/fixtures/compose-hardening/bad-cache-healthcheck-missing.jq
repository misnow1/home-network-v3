(.containers[] | select(.service == "cache")).healthcheck = {present: false, jobs: []}
