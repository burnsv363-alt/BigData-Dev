package edu.henau.bigdata.project4;

import org.apache.hadoop.conf.Configuration;
import org.apache.hadoop.hbase.HBaseConfiguration;
import org.apache.hadoop.hbase.TableName;
import org.apache.hadoop.hbase.client.Connection;
import org.apache.hadoop.hbase.client.ConnectionFactory;
import org.apache.hadoop.hbase.client.Result;
import org.apache.hadoop.hbase.client.ResultScanner;
import org.apache.hadoop.hbase.client.Scan;
import org.apache.hadoop.hbase.client.Table;
import org.apache.hadoop.hbase.filter.PrefixFilter;
import org.apache.hadoop.hbase.util.Bytes;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Queries job_metrics in HBase by job type prefix, time range, and experiment.
 * RowKey format: <jobType>_<yyyyMMddHHmmss>.
 */
public final class MetricsQuery {
    private static final byte[] INFO = Bytes.toBytes("info");
    private static final byte[] TIME = Bytes.toBytes("time");
    private static final byte[] RESOURCE = Bytes.toBytes("resource");

    private MetricsQuery() {
    }

    public static void main(String[] args) throws Exception {
        String typePrefix = null;
        String fromStamp = null;
        String toStamp = null;
        String experiment = null;
        String format = "table";

        for (int i = 0; i < args.length; i++) {
            String arg = args[i];
            if ("--type".equals(arg) && i + 1 < args.length) {
                typePrefix = args[++i];
            } else if ("--from".equals(arg) && i + 1 < args.length) {
                fromStamp = args[++i];
            } else if ("--to".equals(arg) && i + 1 < args.length) {
                toStamp = args[++i];
            } else if ("--experiment".equals(arg) && i + 1 < args.length) {
                experiment = args[++i];
            } else if ("--format".equals(arg) && i + 1 < args.length) {
                format = args[++i];
            } else if ("--help".equals(arg) || "-h".equals(arg)) {
                printUsage();
                return;
            } else {
                System.err.println("Unknown or incomplete argument: " + arg);
                printUsage();
                System.exit(2);
            }
        }

        Configuration conf = HBaseConfiguration.create();
        Scan scan = new Scan();
        if (typePrefix != null && !typePrefix.isEmpty()) {
            scan.setFilter(new PrefixFilter(Bytes.toBytes(typePrefix)));
        }

        List<Map<String, String>> rows = new ArrayList<Map<String, String>>();
        try (Connection connection = ConnectionFactory.createConnection(conf);
             Table table = connection.getTable(TableName.valueOf("job_metrics"));
             ResultScanner scanner = table.getScanner(scan)) {
            for (Result result : scanner) {
                String rowKey = Bytes.toString(result.getRow());
                if (rowKey == null) {
                    continue;
                }
                String rowStamp = extractStamp(rowKey);
                if (fromStamp != null && !fromStamp.isEmpty() && (rowStamp == null || rowStamp.compareTo(fromStamp) < 0)) {
                    continue;
                }
                if (toStamp != null && !toStamp.isEmpty() && (rowStamp == null || rowStamp.compareTo(toStamp) > 0)) {
                    continue;
                }
                String expVal = getCell(result, INFO, "experiment");
                if (experiment != null && !experiment.isEmpty() && !experiment.equals(expVal)) {
                    continue;
                }

                Map<String, String> record = new LinkedHashMap<String, String>();
                record.put("row_key", rowKey);
                record.put("submit_stamp", rowStamp == null ? "" : rowStamp);
                record.put("job_id", getCell(result, INFO, "job_id"));
                record.put("type", getCell(result, INFO, "type"));
                record.put("experiment", expVal);
                record.put("queue", getCell(result, INFO, "queue"));
                record.put("status", getCell(result, INFO, "status"));
                record.put("submit_ms", getCell(result, TIME, "submit_ms"));
                record.put("start_ms", getCell(result, TIME, "start_ms"));
                record.put("finish_ms", getCell(result, TIME, "finish_ms"));
                record.put("elapsed_ms", getCell(result, TIME, "elapsed_ms"));
                record.put("vcore_seconds", getCell(result, RESOURCE, "vcore_seconds"));
                record.put("memory_mb_seconds", getCell(result, RESOURCE, "memory_mb_seconds"));
                record.put("map_tasks", getCell(result, RESOURCE, "map_tasks"));
                record.put("reduce_tasks", getCell(result, RESOURCE, "reduce_tasks"));
                record.put("containers", getCell(result, RESOURCE, "containers"));
                rows.add(record);
            }
        }

        if ("json".equalsIgnoreCase(format)) {
            printJson(rows);
        } else if ("tsv".equalsIgnoreCase(format)) {
            printTsv(rows);
        } else {
            printTable(rows);
        }
    }

    private static void printUsage() {
        System.err.println("Usage: MetricsQuery [--type prefix] [--from yyyyMMddHHmmss] [--to yyyyMMddHHmmss] [--experiment name] [--format table|tsv|json]");
    }

    private static String getCell(Result result, byte[] family, String qualifier) {
        byte[] value = result.getValue(family, Bytes.toBytes(qualifier));
        return value == null ? "" : Bytes.toString(value);
    }

    private static String extractStamp(String rowKey) {
        int idx = rowKey.lastIndexOf('_');
        if (idx < 0 || idx + 1 >= rowKey.length()) {
            return null;
        }
        String tail = rowKey.substring(idx + 1);
        if (tail.length() == 14 && tail.matches("\\d{14}")) {
            return tail;
        }
        return null;
    }

    private static void printTable(List<Map<String, String>> rows) {
        System.out.printf(
                "%-36s %-30s %-12s %-6s %-10s %-10s %-8s %-8s %-4s %-4s %-5s%n",
                "ROWKEY", "JOB_ID", "EXPERIMENT", "QUEUE", "STATUS", "ELAPSED_MS", "VCORE_S", "MB_S", "MAP", "RED", "CONT");
        for (Map<String, String> r : rows) {
            System.out.printf(
                    "%-36s %-30s %-12s %-6s %-10s %-10s %-8s %-8s %-4s %-4s %-5s%n",
                    r.get("row_key"),
                    r.get("job_id"),
                    r.get("experiment"),
                    r.get("queue"),
                    r.get("status"),
                    r.get("elapsed_ms"),
                    r.get("vcore_seconds"),
                    r.get("memory_mb_seconds"),
                    r.get("map_tasks"),
                    r.get("reduce_tasks"),
                    r.get("containers"));
        }
        System.out.println("TOTAL_ROWS=" + rows.size());
    }

    private static void printTsv(List<Map<String, String>> rows) {
        for (Map<String, String> r : rows) {
            System.out.println(String.join("\t",
                    r.get("row_key"),
                    r.get("job_id"),
                    r.get("type"),
                    r.get("experiment"),
                    r.get("queue"),
                    r.get("status"),
                    r.get("submit_ms"),
                    r.get("start_ms"),
                    r.get("finish_ms"),
                    r.get("elapsed_ms"),
                    r.get("vcore_seconds"),
                    r.get("memory_mb_seconds"),
                    r.get("map_tasks"),
                    r.get("reduce_tasks"),
                    r.get("containers")));
        }
    }

    private static void printJson(List<Map<String, String>> rows) {
        StringBuilder sb = new StringBuilder();
        sb.append("[\n");
        for (int i = 0; i < rows.size(); i++) {
            Map<String, String> r = rows.get(i);
            sb.append("  {");
            int colIdx = 0;
            for (Map.Entry<String, String> e : r.entrySet()) {
                if (colIdx++ > 0) {
                    sb.append(", ");
                }
                sb.append('"').append(escapeJson(e.getKey())).append("\": ");
                if (isNumericField(e.getKey()) && e.getValue().matches("-?\\d+")) {
                    sb.append(e.getValue());
                } else {
                    sb.append('"').append(escapeJson(e.getValue())).append('"');
                }
            }
            sb.append(i + 1 < rows.size() ? "},\n" : "}\n");
        }
        sb.append("]");
        System.out.println(sb.toString());
    }

    private static boolean isNumericField(String key) {
        return "submit_ms".equals(key)
                || "start_ms".equals(key)
                || "finish_ms".equals(key)
                || "elapsed_ms".equals(key)
                || "vcore_seconds".equals(key)
                || "memory_mb_seconds".equals(key)
                || "map_tasks".equals(key)
                || "reduce_tasks".equals(key)
                || "containers".equals(key);
    }

    private static String escapeJson(String value) {
        if (value == null) {
            return "";
        }
        StringBuilder out = new StringBuilder(value.length());
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            switch (c) {
                case '\\':
                    out.append("\\\\");
                    break;
                case '"':
                    out.append("\\\"");
                    break;
                case '\n':
                    out.append("\\n");
                    break;
                case '\r':
                    out.append("\\r");
                    break;
                case '\t':
                    out.append("\\t");
                    break;
                default:
                    out.append(c);
            }
        }
        return out.toString();
    }
}
