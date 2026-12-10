# syntax=docker/dockerfile:1

ARG NGINX_FROM_IMAGE=nginx:mainline

FROM ${NGINX_FROM_IMAGE} AS builder

ARG ENABLED_MODULES="ndk lua"
ARG DEBIAN_FRONTEND=noninteractive

SHELL ["/bin/bash", "-exo", "pipefail", "-c"]

RUN if [ "$ENABLED_MODULES" = "" ]; then \
        echo "No additional modules enabled, exiting"; \
        exit 1; \
    fi

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
    && apt-get update \
    && apt-get install -y --no-install-suggests --no-install-recommends \
                patch make wget git devscripts debhelper dpkg-dev \
                quilt lsb-release build-essential libxml2-utils xsltproc \
                equivs g++ libparse-recdescent-perl \
    && XSLSCRIPT_SHA512="f7194c5198daeab9b3b0c3aebf006922c7df1d345d454bd8474489ff2eb6b4bf8e2ffe442489a45d1aab80da6ecebe0097759a1e12cc26b5f0613d05b7c09ffa *stdin" \
    && wget -O /tmp/xslscript.pl https://raw.githubusercontent.com/nginx/xslscript/9204424259c343ca08a18a78915f40f28025e093/xslscript.pl \
    && if [ "$(cat /tmp/xslscript.pl | openssl sha512 -r)" = "$XSLSCRIPT_SHA512" ]; then \
        echo "XSLScript checksum verification succeeded!"; \
        chmod +x /tmp/xslscript.pl; \
        mv /tmp/xslscript.pl /usr/local/bin/; \
    else \
        echo "XSLScript checksum verification failed!"; \
        exit 1; \
    fi \
    && git clone --depth 1 -b ${NGINX_VERSION}-${PKG_RELEASE%%~*} https://github.com/nginx/pkg-oss/ \
    && cd pkg-oss \
    && mkdir /tmp/packages \
    && for module in $ENABLED_MODULES; do \
        echo "Building $module for nginx-$NGINX_VERSION"; \
        if [ -d /modules/$module ]; then \
            echo "Building $module from user-supplied sources"; \
            # check if module sources file is there and not empty
            if [ ! -s /modules/$module/source ]; then \
                echo "No source file for $module in modules/$module/source, exiting"; \
                exit 1; \
            fi; \
            # some modules require build dependencies
            if [ -f /modules/$module/build-deps ]; then \
                echo "Installing $module build dependencies"; \
                apt-get install -y --no-install-suggests --no-install-recommends $(cat /modules/$module/build-deps | xargs); \
            fi; \
            # if a module has a build dependency that is not in a distro, provide a
            # shell script to fetch/build/install those
            # note that shared libraries produced as a result of this script will
            # not be copied from the builder image to the main one so build static
            if [ -x /modules/$module/prebuild ]; then \
                echo "Running prebuild script for $module"; \
                /modules/$module/prebuild; \
            fi; \
            /pkg-oss/build_module.sh -v $NGINX_VERSION -f -y -o /tmp/packages -n $module $(cat /modules/$module/source); \
            BUILT_MODULES="$BUILT_MODULES $(echo $module | tr '[A-Z]' '[a-z]' | tr -d '[/_\-\.\t ]')"; \
        elif make -C /pkg-oss/debian list | grep -P "^$module\s+\d" > /dev/null; then \
            echo "Building $module from pkg-oss sources"; \
            cd /pkg-oss/debian; \
            make rules-module-$module BASE_VERSION=$NGINX_VERSION NGINX_VERSION=$NGINX_VERSION; \
            mk-build-deps --install --tool="apt-get -o Debug::pkgProblemResolver=yes --no-install-recommends --yes" debuild-module-$module/nginx-$NGINX_VERSION/debian/control; \
            make module-$module BASE_VERSION=$NGINX_VERSION NGINX_VERSION=$NGINX_VERSION; \
            find ../../ -maxdepth 1 -mindepth 1 -type f -name "*.deb" -exec mv -v {} /tmp/packages/ \;; \
            BUILT_MODULES="$BUILT_MODULES $module"; \
        else \
            echo "Don't know how to build $module module, exiting"; \
            exit 1; \
        fi; \
    done \
    && echo "BUILT_MODULES=\"$BUILT_MODULES\"" > /tmp/packages/modules.env

FROM ${NGINX_FROM_IMAGE} AS crowdsec

ARG BOUNCER_VERSION=v1.2.6
ARG BOUNCER_SHA256=17ea1e5a4805dd292263dd62a07409a9dfcbd4e9a4b62beca2c15abcda7227ae
ARG DEBIAN_FRONTEND=noninteractive
ARG LIB_PATH=/usr/local/lua/crowdsec
ARG DATA_PATH=/var/lib/crowdsec/lua
ARG LUA_MOD_DIR=./lua-mod

ADD --checksum=sha256:${BOUNCER_SHA256} \
    https://github.com/crowdsecurity/cs-nginx-bouncer/releases/download/${BOUNCER_VERSION}/crowdsec-nginx-bouncer.tgz \
    /tmp/bouncer.tgz

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
    && apt-get update \
    && apt-get install --no-install-suggests --no-install-recommends -y \
        lua5.1 liblua5.1-dev luarocks gcc libc6-dev make \
    && tar xzf /tmp/bouncer.tgz -C /tmp \
    && cd /tmp/crowdsec-nginx-bouncer-*/ \
    && mkdir -p "${LIB_PATH}/plugins/crowdsec" "${DATA_PATH}/templates" \
    && cp -r ${LUA_MOD_DIR}/lib/* "${LIB_PATH}/" \
    && cp -r ${LUA_MOD_DIR}/templates/* "${DATA_PATH}/templates/" \
    && luarocks install --tree /usr/local lua-cjson 2.1.0.10-1 \
    && mkdir -p /export/lib /export/data /export/lualib /export/luashare \
    && cp -a "${LIB_PATH}/." /export/lib/ \
    && cp -a "${DATA_PATH}/." /export/data/ \
    && cp -a /usr/local/lib/lua/. /export/lualib/ \
    && cp -a /usr/local/share/lua/. /export/luashare/ \
    && cp -a "${LIB_PATH}/resty" /export/luashare/5.1/ \
    && test -f /export/lib/resty/http.lua \
    && test -f /export/lib/resty/string.lua \
    && test -f /export/lualib/5.1/cjson.so

FROM ${NGINX_FROM_IMAGE}

LABEL crowdsec.enable=true
LABEL crowdsec.labels.type=nginx

ARG DEBIAN_FRONTEND=noninteractive
ARG LIB_PATH=/usr/local/lua/crowdsec
ARG DATA_PATH=/var/lib/crowdsec/lua
ARG CONFIG_PATH=/etc/crowdsec/bouncers/

RUN --mount=type=bind,from=builder,source=/tmp/packages,target=/tmp/packages \
    --mount=type=bind,from=crowdsec,source=/export,target=/tmp/crowdsec \
    apt-get update \
    && . /tmp/packages/modules.env \
    && debs="" \
    && for module in $BUILT_MODULES; do \
         debs="$debs /tmp/packages/nginx-module-${module}_${NGINX_VERSION}"*.deb; \
       done \
    && apt-get install --no-install-suggests --no-install-recommends -y $debs \
    && mkdir -p "${LIB_PATH}" "${DATA_PATH}" /usr/local/lib/lua /usr/local/share/lua "${CONFIG_PATH}" \
    && cp -a /tmp/crowdsec/lib/. "${LIB_PATH}/" \
    && cp -a /tmp/crowdsec/data/. "${DATA_PATH}/" \
    && cp -a /tmp/crowdsec/lualib/. /usr/local/lib/lua/ \
    && cp -a /tmp/crowdsec/luashare/. /usr/local/share/lua/ \
    && rm -rf /var/lib/apt/lists/*
