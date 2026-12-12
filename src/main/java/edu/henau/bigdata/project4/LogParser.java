package edu.henau.bigdata.project4;

import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Calgary-HTTP lines look like:
 * local - - [24/Oct/1994:13:41:41 -0600] "GET index.html HTTP/1.0" 200 150
 * Lines that do not match are dropped. The trace has no directory and no client
 * address: host is only "local" or "remote", and the request target is a bare filename.
 */
public final class LogParser {
    static final Pattern LINE = Pattern.compile(
            "^(\\S+)\\s+\\S+\\s+\\S+\\s+\\[(\\d{2})/([A-Za-z]{3})/(\\d{4}):\\d{2}:\\d{2}:\\d{2}\\s+[+-]\\d{4}\\]\\s+\"[A-Z]+\\s+(\\S+)\\s+HTTP/\\d\\.\\d\"\\s+(\\d{3})\\s+\\S+\\s*$");

    private static final Map<String, String> MONTHS = new HashMap<String, String>();

    static {
        MONTHS.put("jan", "01");
        MONTHS.put("feb", "02");
        MONTHS.put("mar", "03");
        MONTHS.put("apr", "04");
        MONTHS.put("may", "05");
        MONTHS.put("jun", "06");
        MONTHS.put("jul", "07");
        MONTHS.put("aug", "08");
        MONTHS.put("sep", "09");
        MONTHS.put("oct", "10");
        MONTHS.put("nov", "11");
        MONTHS.put("dec", "12");
    }

    private LogParser() {
    }

    public static ParsedLine parse(String raw) {
        if (raw == null) {
            return null;
        }
        Matcher matcher = LINE.matcher(raw);
        if (!matcher.matches()) {
            return null;
        }
        String month = monthNumber(matcher.group(3));
        if (month == null) {
            return null;
        }
        return new ParsedLine(
                matcher.group(1),
                matcher.group(2),
                matcher.group(3),
                matcher.group(4),
                matcher.group(5),
                matcher.group(6));
    }

    public static String monthNumber(String month) {
        if (month == null) {
            return null;
        }
        return MONTHS.get(month.toLowerCase(Locale.ROOT));
    }

    /** Filename only. Query strings such as map coordinates are not keywords. */
    public static String barePath(String requestTarget) {
        int query = requestTarget.indexOf('?');
        if (query >= 0) {
            return requestTarget.substring(0, query);
        }
        return requestTarget;
    }

    /**
     * Extension token. The published trace stripped directories and search keywords,
     * so the token is the file extension (html, gif, map), not a query word.
     * Returns null when there is no alphabetic extension.
     */
    public static String extensionToken(String requestTarget) {
        String bare = barePath(requestTarget);
        int dot = bare.lastIndexOf('.');
        if (dot < 0 || dot == bare.length() - 1) {
            return null;
        }
        String ext = bare.substring(dot + 1).toLowerCase(Locale.ROOT);
        if (!ext.matches("[a-z][a-z0-9]{0,7}")) {
            return null;
        }
        return ext;
    }

    public static String clientClass(String host) {
        if ("local".equals(host) || "remote".equals(host)) {
            return host;
        }
        return "other";
    }
}
