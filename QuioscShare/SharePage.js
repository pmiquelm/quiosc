// Runs in Safari's page when the owner taps Share → Quiosc (the share
// extension's JavaScript preprocessing file). Hands back a copy of the page as
// Safari shows it right now, with the owner's own logins, so Quiosc can keep
// it whole, pictures included, and open it offline.
//
// The copy is made from a clone; the page itself is not touched. In the clone:
// each picture points at the one Safari actually shows, pictures not loaded yet
// (lazy) point at their real address, and scripts are dropped (the saved copy
// is opened with page scripts off, as every Quiosc saved copy is).
var SharePage = function() {};

SharePage.prototype = {
    run: function(args) {
        var html = "";
        try {
            var live = document.documentElement.querySelectorAll("img");
            var root = document.documentElement.cloneNode(true);
            var copies = root.querySelectorAll("img");
            var lazyNames = ["data-src", "data-lazy-src", "data-original", "data-url", "data-hi-res-src"];
            for (var i = 0; i < copies.length && i < live.length; i++) {
                var img = copies[i];
                var src = live[i].currentSrc || "";
                if (!src || src.indexOf("data:") === 0) {
                    for (var n = 0; n < lazyNames.length; n++) {
                        var v = img.getAttribute(lazyNames[n]);
                        if (v) { src = new URL(v, document.baseURI).href; break; }
                    }
                }
                if (src && src.indexOf("data:") !== 0) {
                    img.setAttribute("src", src);
                    img.removeAttribute("srcset");
                    img.removeAttribute("sizes");
                }
                img.removeAttribute("loading");
            }
            // <source> would override the src chosen above.
            root.querySelectorAll("picture source").forEach(function(s) { s.remove(); });
            // With scripts off these would show "please turn on JavaScript"
            // boxes and duplicate pictures.
            root.querySelectorAll("script, noscript").forEach(function(s) { s.remove(); });
            var base = root.querySelector("head base");
            if (!base && root.querySelector("head")) {
                base = document.createElement("base");
                base.setAttribute("href", document.baseURI);
                root.querySelector("head").prepend(base);
            }
            html = "<!DOCTYPE html>\n" + root.outerHTML;
        } catch (e) {
            html = "";
        }
        args.completionFunction({ "html": html, "url": document.URL, "title": document.title });
    },

    finalize: function(args) {}
};

var ExtensionPreprocessingJS = new SharePage;
