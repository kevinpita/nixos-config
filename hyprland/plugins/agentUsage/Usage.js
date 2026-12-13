.pragma library

function percent(window) {
    return typeof window?.used === "number" ? Math.round(100 - window.used) : null;
}

function plan(group) {
    const week = group.windows.find(w => w.label === "Weekly" || w.label === "7d");
    const short = group.windows.find(w => w.label === "5h");
    return {
        label: group.label,
        details: [],
        outer: week ?? short,
        inner: week ? short : null,
        extra: group.windows.filter(w => w !== week && w !== short)
    };
}

function barPercent(groups) {
    let left = null;
    for (const group of groups) {
        const weekly = group.outer?.label === "5h" ? null : percent(group.outer);
        const values = weekly !== null ? [weekly] : [percent(group.outer), percent(group.inner), ...group.extra.map(percent)];
        for (const value of values) {
            if (value !== null && (left === null || value < left))
                left = value;
        }
    }
    return left;
}

function pace(window, now) {
    const reset = window?.resetAt * 1000;
    if (!(reset > now) || percent(window) === null)
        return null;
    // The weekly marker budgets through local midnight, the short one through now.
    const short = window.label === "5h";
    const horizon = short ? now : new Date(now).setHours(24, 0, 0, 0);
    return Math.max(0, Math.min(1, (reset - horizon) / (short ? 18000000 : 604800000)));
}

function resetIn(window, now) {
    if (!window?.resetAt)
        return "—";
    const minutes = Math.ceil((window.resetAt * 1000 - now) / 60000);
    if (minutes <= 0)
        return "now";
    if (minutes < 60)
        return minutes + "m";
    if (minutes < 600) {
        const m = minutes % 60;
        return Math.floor(minutes / 60) + "h" + (m ? String(m).padStart(2, "0") : "");
    }
    const hours = Math.round(minutes / 60);
    if (hours < 24)
        return hours + "h";
    const days = Math.floor(hours / 24);
    return days + "d" + (hours % 24 && days < 10 ? hours % 24 + "h" : "");
}

function tokenDay(day, provider, computer, includeCache) {
    // Each filter shows the day's subtotals under the other filter.
    const subscriptions = new Map();
    const computers = new Map();
    let total = 0;
    for (const row of day.usage) {
        const tokens = row.input + row.output + (includeCache ? row.cache_read + row.cache_write + (row.unclassified ?? 0) : 0);
        const matchesHost = !computer || row.host === computer;
        const matchesProvider = !provider || row.provider === provider;
        if (matchesHost)
            subscriptions.set(row.provider, (subscriptions.get(row.provider) ?? 0) + tokens);
        if (matchesProvider)
            computers.set(row.host, (computers.get(row.host) ?? 0) + tokens);
        if (matchesHost && matchesProvider)
            total += tokens;
    }
    return {subscriptions, computers, total};
}

function compact(value) {
    if (value >= 1e9) return (value / 1e9).toFixed(1).replace(/\.0$/, "") + "B";
    if (value >= 1e6) return (value / 1e6).toFixed(1).replace(/\.0$/, "") + "M";
    if (value >= 1e3) return (value / 1e3).toFixed(1).replace(/\.0$/, "") + "K";
    return String(value);
}
