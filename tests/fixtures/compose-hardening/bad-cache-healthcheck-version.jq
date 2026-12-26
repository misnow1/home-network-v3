(.containers[] | select(.service == "cache")).healthcheck = ["CMD", "valkey-server", "--version"]
