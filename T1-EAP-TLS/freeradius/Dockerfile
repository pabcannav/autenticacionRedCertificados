FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y \
    freeradius \
    freeradius-utils \
    freeradius-common \
    openssl \
    ca-certificates \
    curl \
    freeradius-ldap \
    ldap-utils \
    eapoltest \
    && rm -rf /var/lib/apt/lists/*

EXPOSE 1812/udp
EXPOSE 1813/udp

CMD ["freeradius", "-X"]
