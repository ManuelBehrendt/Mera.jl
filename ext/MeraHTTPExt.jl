module MeraHTTPExt

# Zulip messages and uploads for notifyme. Loaded by `using HTTP`, so Mera does not load HTTP
# and its dependencies for everyone.

using Mera, HTTP

# HTTP 2 renamed the read timeout: `readtimeout` still works there but warns that it is
# deprecated, and `read_idle_timeout` is the same setting. HTTP 1 knows only `readtimeout`.
_timeout_kwargs(timeout, http_version::VersionNumber=pkgversion(HTTP)) =
    http_version >= v"2" ? (connect_timeout=Int(timeout), read_idle_timeout=Int(timeout)) :
                           (connect_timeout=Int(timeout), readtimeout=Int(timeout))

Mera._zulip_post_form(url, headers, form; timeout) =
    String(HTTP.request("POST", url, headers, HTTP.Form(form); _timeout_kwargs(timeout)...).body)

Mera._zulip_post_bytes(url, headers, body; timeout) =
    String(HTTP.request("POST", url, headers, body; _timeout_kwargs(timeout)...).body)

end
