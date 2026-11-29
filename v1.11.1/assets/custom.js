/* MERA.jl Custom Documentation JavaScript */

/* Placeholder for existing custom functionality */
/* This file ensures compatibility with the current build system */


console.log('MERA.jl documentation loaded successfully');

// ===========================================================================
// Multi-code tabs (code-switcher)
// Renders converter-emitted <div class="mera-tabs"> groups as tab bars.
// The selected code is synced across every group and page via localStorage
// (sphinx-tabs behaviour); a hash link into a hidden tab opens that tab.
// Without JS the sections simply render stacked (see custom.css).
// ===========================================================================
(function () {
    const KEY = 'mera-simcode';
    function initTabs() {
        const groups = Array.from(document.querySelectorAll('.mera-tabs'));
        if (!groups.length) return;

        function selectGroup(group, code) {
            const tabs = Array.from(group.querySelectorAll(':scope > .mera-tab'));
            const target = tabs.find(t => t.dataset.code === code) || tabs[0];
            if (!target) return;
            tabs.forEach(t => t.classList.toggle('mera-tab-active', t === target));
            group.querySelectorAll(':scope > .mera-tab-bar > .mera-tab-btn').forEach(b =>
                b.classList.toggle('mera-tab-btn-active', b.dataset.code === target.dataset.code));
        }
        function selectAll(code, save) {
            groups.forEach(g => selectGroup(g, code));
            if (save) { try { localStorage.setItem(KEY, code); } catch (e) { /* private mode */ } }
        }

        groups.forEach(group => {
            const tabs = Array.from(group.querySelectorAll(':scope > .mera-tab'));
            if (!tabs.length) return;
            group.classList.add('mera-tabs-js');
            const bar = document.createElement('div');
            bar.className = 'mera-tab-bar';
            tabs.forEach(tab => {
                const btn = document.createElement('button');
                btn.type = 'button';
                btn.className = 'mera-tab-btn';
                btn.textContent = tab.dataset.code;
                btn.dataset.code = tab.dataset.code;
                btn.addEventListener('click', () => selectAll(tab.dataset.code, true));
                bar.appendChild(btn);
            });
            group.insertBefore(bar, group.firstChild);
        });

        let saved = null;
        try { saved = localStorage.getItem(KEY); } catch (e) { /* private mode */ }
        selectAll(saved, false);

        function revealHash() {
            if (!location.hash) return;
            let el = null;
            try { el = document.querySelector(decodeURIComponent(location.hash)); } catch (e) { return; }
            if (!el) return;
            const tab = el.closest('.mera-tab');
            if (tab && !tab.classList.contains('mera-tab-active')) {
                selectAll(tab.dataset.code, false);
                el.scrollIntoView();
            }
        }
        window.addEventListener('hashchange', revealHash);
        revealHash();
    }
    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', initTabs);
    } else {
        initTabs();
    }
})();

// ===========================================================================
// Logo downloads
// The table on the logo page is written in Markdown, so that Documenter
// rewrites the file paths for the page depth it is building. Markdown cannot
// set the download attribute, so add it here and the links save the file
// instead of opening it. Without JS they still work, they just open.
// ===========================================================================
(function () {
    function markDownloads() {
        document.querySelectorAll('.logo-downloads a[href]').forEach(a => a.setAttribute('download', ''));
    }
    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', markDownloads);
    } else {
        markDownloads();
    }
})();

// GoatCounter Analytics (invisible, privacy-focused)
// Only visible to site owner for documentation usage statistics
(function() {
    // Only load analytics on production (not local development)
    if (window.location.hostname === 'manuelbehrendt.github.io') {
        // Use official GoatCounter script format
        const script = document.createElement('script');
        script.setAttribute('data-goatcounter', 'https://mera-julia.goatcounter.com/count');
        script.async = true;
        script.src = '//gc.zgo.at/count.js';
        
        // Add to head
        document.head.appendChild(script);
        
        console.log('📊 GoatCounter analytics loaded for documentation tracking');
    }
})();
// ===========================================================================
// AI assistants: Context7's chat button at the bottom right, and a link under
// the logo to the page that explains it. The chat answers from Mera's indexed
// documentation; Context7 runs it, so it loads on the published site only.
// ===========================================================================
(function () {
    function addSidebarLink() {
        const logo = document.querySelector('.docs-sidebar .docs-logo');
        if (!logo || document.querySelector('.mera-ai-link')) return;
        const base = typeof documenterBaseURL !== 'undefined' ? documenterBaseURL : '.';
        // the published site has pretty URLs (assistant/), a local build has assistant.html
        const page = window.location.pathname.endsWith('.html') ? 'assistant.html' : 'assistant/';
        const link = document.createElement('a');
        link.className = 'mera-ai-link';
        link.href = base.replace(/\/$/, '') + '/' + page;
        link.textContent = '🤖 Ask AI about Mera';
        link.title = 'Chat at the bottom right, or connect your coding assistant';
        logo.insertAdjacentElement('afterend', link);
    }
    function addChat() {
        if (window.location.hostname !== 'manuelbehrendt.github.io') return;
        const s = document.createElement('script');
        s.src = 'https://context7.com/widget.js';
        s.setAttribute('data-library', '/manuelbehrendt/mera.jl');
        s.setAttribute('data-color', '#0E9F95');
        s.setAttribute('data-placeholder', 'How do I make a face-on surface density map?');
        s.setAttribute('data-welcome-message',
            'Ask about Mera.jl. Answers come from the Mera documentation through Context7, ' +
            'a separate service. Check the code before you trust a number.');
        s.async = true;
        document.body.appendChild(s);
        addHint();
    }
    // A label next to the chat button, so it is not mistaken for decoration. It goes away
    // for good once the visitor opens the chat or closes the label.
    function addHint() {
        const KEY = 'mera-ai-hint-seen';
        try { if (localStorage.getItem(KEY)) return; } catch (e) { }
        const hint = document.createElement('div');
        hint.className = 'mera-ai-hint';
        hint.innerHTML = '<span>Ask AI about Mera</span><span class="mera-ai-hint-arrow">→</span>' +
                         '<button type="button" aria-label="Hide">×</button>';
        function hide() {
            hint.remove();
            try { localStorage.setItem(KEY, '1'); } catch (e) { }
        }
        hint.querySelector('button').addEventListener('click', hide);
        // clicks inside the chat arrive with the widget's host element as target
        document.addEventListener('click', e => {
            if (e.target && e.target.id === 'context7-widget') hide();
        });
        document.body.appendChild(hint);
    }
    function init() { addSidebarLink(); addChat(); }
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
    else init();
})();
