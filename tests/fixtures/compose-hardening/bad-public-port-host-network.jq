(.containers[] | select(.service == "web")).network_mode = "host"
