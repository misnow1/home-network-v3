(.containers[] | select(.service == "cache")).cap_add = ["CAP_CHOWN"]
