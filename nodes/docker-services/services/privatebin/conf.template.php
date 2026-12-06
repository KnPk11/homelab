; https://github.com/PrivateBin/PrivateBin/blob/master/cfg/conf.sample.php

[main]
basepath = "https://${PRIVATEBIN_DOMAIN}/"
; header = "X_FORWARDED_FOR"
fileupload = true
; 14 MiB encrypted payload (~10.5 MB raw attachment) — stays safely below the
; 15M nginx client_max_body_size and container PHP post_max_size caps.
sizelimit = 14680064
forcehttps = true

[expire]
default = "1day"

[model]
; where to store pastes
class = Filesystem

[model_options]
dir = PATH "data"

[traffic]
limit = 5
; IPs or subnets that are not subject to the rate limit
exempted = "192.168.50.0/24,192.168.88.0/24,10.0.0.0/8,100.64.0.0/10"

; IPs or subnets that are allowed to create
creators = "192.168.50.0/24,192.168.88.0/24,10.0.0.0/8,100.64.0.0/10"
