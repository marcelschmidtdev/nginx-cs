# syntax=docker/dockerfile:1

ARG NGINX_FROM_IMAGE=nginx:mainline
ARG BOUNCER_VERSION=v1.2.6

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
    && mkdir /tmp/packages || exit $?; \
    for module in $ENABLED_MODULES; do \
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
            package_module="$(printf '%s' "$module" | tr '[A-Z]' '[a-z]' | tr -d '[/_\-\.\t ]')"; \
        elif make -C /pkg-oss/debian list | grep -P "^$module\s+\d" > /dev/null; then \
            echo "Building $module from pkg-oss sources"; \
            cd /pkg-oss/debian; \
            make rules-module-$module BASE_VERSION=$NGINX_VERSION NGINX_VERSION=$NGINX_VERSION; \
            mk-build-deps --install --tool="apt-get -o Debug::pkgProblemResolver=yes --no-install-recommends --yes" debuild-module-$module/nginx-$NGINX_VERSION/debian/control; \
            make module-$module BASE_VERSION=$NGINX_VERSION NGINX_VERSION=$NGINX_VERSION; \
            find ../../ -maxdepth 1 -mindepth 1 -type f -name "*.deb" -exec mv -v {} /tmp/packages/ \;; \
            package_module="$module"; \
        else \
            echo "Don't know how to build $module module, exiting"; \
            exit 1; \
        fi; \
        package_pattern="nginx-module-${package_module}_${NGINX_VERSION}*.deb"; \
        if [ -z "$(find /tmp/packages -maxdepth 1 -type f -name "$package_pattern" -print -quit)" ]; then \
            echo "Missing package for $module: $package_pattern" >&2; \
            exit 1; \
        fi; \
        BUILT_MODULES="$BUILT_MODULES $package_module"; \
    done; \
    echo "BUILT_MODULES=\"$BUILT_MODULES\"" > /tmp/packages/modules.env

FROM ${NGINX_FROM_IMAGE} AS crowdsec

ARG BOUNCER_VERSION
ARG BOUNCER_SHA256=17ea1e5a4805dd292263dd62a07409a9dfcbd4e9a4b62beca2c15abcda7227ae
ARG LUA_RESTY_OPENSSL_VERSION=1.10.1
ARG LUA_RESTY_OPENSSL_SHA256=27085e7a1069e6c19f8e6deb477272a9ad1faa63050361aeea6c28c32d1439fb
ARG LIB_PATH=/usr/local/lua/crowdsec
ARG DATA_PATH=/var/lib/crowdsec/lua
ARG LUA_MOD_DIR=./lua-mod

ADD --checksum=sha256:${BOUNCER_SHA256} \
    https://github.com/crowdsecurity/cs-nginx-bouncer/releases/download/${BOUNCER_VERSION}/crowdsec-nginx-bouncer.tgz \
    /tmp/bouncer.tgz

ADD --checksum=sha256:${LUA_RESTY_OPENSSL_SHA256} \
    https://codeload.github.com/fffonion/lua-resty-openssl/tar.gz/refs/tags/${LUA_RESTY_OPENSSL_VERSION} \
    /tmp/lua-resty-openssl.tgz

# The packaged LuaJIT does not honor table __len, so call the chain's count method.
RUN tar xzf /tmp/bouncer.tgz -C /tmp \
    && tar xzf /tmp/lua-resty-openssl.tgz -C /tmp \
    && cd /tmp/crowdsec-nginx-bouncer-*/ \
    && mkdir -p "${LIB_PATH}/plugins/crowdsec" "${DATA_PATH}/templates" \
    && cp -r ${LUA_MOD_DIR}/lib/* "${LIB_PATH}/" \
    && sed -i 's/if #cert_chain < 1 then/if cert_chain:count() < 1 then/' "${LIB_PATH}/resty/http_connect.lua" \
    && cp -a "/tmp/lua-resty-openssl-${LUA_RESTY_OPENSSL_VERSION}/lib/resty/." "${LIB_PATH}/resty/" \
    && cp -r ${LUA_MOD_DIR}/templates/* "${DATA_PATH}/templates/" \
    && mkdir -p /export/lib /export/data /export/luashare/5.1 \
    && cp -a "${LIB_PATH}/." /export/lib/ \
    && cp -a "${DATA_PATH}/." /export/data/ \
    && cp -a "${LIB_PATH}/resty" /export/luashare/5.1/ \
    && cp "/tmp/lua-resty-openssl-${LUA_RESTY_OPENSSL_VERSION}/LICENSE" /export/lua-resty-openssl.LICENSE \
    && test -f /export/lib/resty/http.lua \
    && test -f /export/lib/resty/string.lua

FROM ${NGINX_FROM_IMAGE}

ARG BOUNCER_VERSION

LABEL crowdsec.enable=true
LABEL crowdsec.labels.type=nginx
LABEL crowdsec.bouncer.version="${BOUNCER_VERSION}"

ARG DEBIAN_FRONTEND=noninteractive
ARG LIB_PATH=/usr/local/lua/crowdsec
ARG DATA_PATH=/var/lib/crowdsec/lua
ARG CONFIG_PATH=/etc/crowdsec/bouncers/

COPY ./entrypoint/05-load-lua-modules.sh /docker-entrypoint.d
COPY ./entrypoint/40-crowdsec-config.sh /docker-entrypoint.d

RUN --mount=type=bind,from=builder,source=/tmp/packages,target=/tmp/packages \
    --mount=type=bind,from=crowdsec,source=/export,target=/tmp/crowdsec \
    apt-get update \
    && . /tmp/packages/modules.env \
    && debs="" \
    && for module in $BUILT_MODULES; do \
         debs="$debs /tmp/packages/nginx-module-${module}_${NGINX_VERSION}"*.deb; \
       done \
    && apt-get install --no-install-suggests --no-install-recommends -y $debs lua-cjson \
    && cjson_module="$(dpkg-query -L lua-cjson | grep '/lua/5[.]1/cjson[.]so$')" \
    && test -f "$cjson_module" \
    && mkdir -p "${LIB_PATH}" "${DATA_PATH}" /usr/local/lib/lua/5.1 /usr/local/share/lua "${CONFIG_PATH}" \
    && ln -s "$cjson_module" /usr/local/lib/lua/5.1/cjson.so \
    && cp -a /tmp/crowdsec/lib/. "${LIB_PATH}/" \
    && cp -a /tmp/crowdsec/data/. "${DATA_PATH}/" \
    && cp -a /tmp/crowdsec/luashare/. /usr/local/share/lua/ \
    && install -D -m 0644 /tmp/crowdsec/lua-resty-openssl.LICENSE /usr/share/doc/lua-resty-openssl/copyright \
    && rm -rf /var/lib/apt/lists/*
