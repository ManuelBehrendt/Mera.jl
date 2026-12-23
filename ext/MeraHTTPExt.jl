module MeraHTTPExt

# Zulip messages and uploads for notifyme. Loaded by `using HTTP`, so Mera does not load HTTP
# and its dependencies for everyone.

using Mera, HTTP

Mera._zulip_post_form(url, headers, form; timeout) =
    String(HTTP.request("POST", url, headers, HTTP.Form(form);
                        connect_timeout=Int(timeout), readtimeout=Int(timeout)).body)

Mera._zulip_post_bytes(url, headers, body; timeout) =
    String(HTTP.request("POST", url, headers, body;
                        connect_timeout=Int(timeout), readtimeout=Int(timeout)).body)

end
