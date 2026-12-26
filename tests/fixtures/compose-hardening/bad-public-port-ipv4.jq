(.containers[] | select(.service == "web")).ports += [{container_port: "9000/tcp", host_ip: "0.0.0.0"}]
