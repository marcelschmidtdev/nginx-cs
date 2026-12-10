Builds a Nginx container with LUA and Crowdsec-Nginx-bouncer integration.

# Requirements

Requires Crowdsec to be installed either on the host or a different container. CrowdSec LAPI can be configured in `crowdsec-nginx-bouncer.conf` (see below)

# Build
`docker build . -t nginx-cs:latest`

# Enable Crowdsec Bouncer
* Add [Nginx config](https://github.com/crowdsecurity/cs-nginx-bouncer/blob/main/nginx/crowdsec_nginx.conf) to your `conf.d`
* Bind your bouncer config to`/etc/crowdsec/bouncers/crowdsec-nginx-bouncer.conf`, see [option reference](https://docs.crowdsec.net/u/bouncers/nginx/#component-configuration)
* Add this at the top of your `nginx.conf`
   ```
   load_module modules/ndk_http_module.so;
   load_module modules/ngx_http_lua_module.so;
    ```

# Enable WAF
* From the host or container where Crowdsec is installed, follow [this guide](https://docs.crowdsec.net/docs/appsec/quickstart/nginxopenresty/)
* In `crowdsec-nginx-bouncer.conf` point `APPSEC_URL` to your host or Crowdsec container
* Verify if `curl -I http://<your-server>/.env` gets blocked

