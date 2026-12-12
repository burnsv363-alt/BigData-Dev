package edu.henau.bigdata.project4;

import java.io.BufferedReader;
import java.io.FileInputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.TreeMap;

/** Local check of the same parser the MapReduce jobs use. Not a cluster job. */
public final class LocalStatusCheck {
    private LocalStatusCheck() {
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 1) {
            System.err.println("Usage: LocalStatusCheck <calgary_access_log>");
            System.exit(2);
        }
        long ok = 0;
        long bad = 0;
        Map<String, Long> status = new TreeMap<String, Long>();
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                new FileInputStream(args[0]), StandardCharsets.ISO_8859_1))) {
            String line;
            while ((line = reader.readLine()) != null) {
                ParsedLine parsed = LogParser.parse(line);
                if (parsed == null) {
                    bad++;
                    continue;
                }
                ok++;
                Long count = status.get(parsed.status);
                status.put(parsed.status, count == null ? 1L : count + 1L);
            }
        }
        System.out.println("ok_line=" + ok);
        System.out.println("bad_line=" + bad);
        for (Map.Entry<String, Long> entry : status.entrySet()) {
            System.out.println(entry.getKey() + "\t" + entry.getValue());
        }
    }
}
