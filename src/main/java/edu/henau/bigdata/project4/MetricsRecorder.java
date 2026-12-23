package edu.henau.bigdata.project4;

import org.apache.hadoop.conf.Configuration;
import org.apache.hadoop.hbase.HBaseConfiguration;
import org.apache.hadoop.hbase.TableName;
import org.apache.hadoop.hbase.client.Connection;
import org.apache.hadoop.hbase.client.ConnectionFactory;
import org.apache.hadoop.hbase.client.Put;
import org.apache.hadoop.hbase.client.Table;
import org.apache.hadoop.hbase.util.Bytes;

/**
 * Writes one job_metrics row. Row key is jobType + "_" + submitTime.
 * Run on the cluster with hbase classpath, after the table exists.
 */
public final class MetricsRecorder {
    private static final byte[] INFO = Bytes.toBytes("info");
    private static final byte[] TIME = Bytes.toBytes("time");
    private static final byte[] RESOURCE = Bytes.toBytes("resource");

    private MetricsRecorder() {
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 14 && args.length != 15) {
            System.err.println("Usage: MetricsRecorder rowKey jobId type queue status submitMs startMs finishMs elapsedMs vcoreSeconds memoryMbSeconds maps reduces containers [experiment]");
            System.exit(2);
        }
        String experiment = args.length == 15 ? args[14] : "default";
        Configuration conf = HBaseConfiguration.create();
        try (Connection connection = ConnectionFactory.createConnection(conf);
             Table table = connection.getTable(TableName.valueOf("job_metrics"))) {
            Put put = new Put(Bytes.toBytes(args[0]));
            put.addColumn(INFO, Bytes.toBytes("job_id"), Bytes.toBytes(args[1]));
            put.addColumn(INFO, Bytes.toBytes("type"), Bytes.toBytes(args[2]));
            put.addColumn(INFO, Bytes.toBytes("queue"), Bytes.toBytes(args[3]));
            put.addColumn(INFO, Bytes.toBytes("status"), Bytes.toBytes(args[4]));
            put.addColumn(INFO, Bytes.toBytes("experiment"), Bytes.toBytes(experiment));
            put.addColumn(TIME, Bytes.toBytes("submit_ms"), Bytes.toBytes(args[5]));
            put.addColumn(TIME, Bytes.toBytes("start_ms"), Bytes.toBytes(args[6]));
            put.addColumn(TIME, Bytes.toBytes("finish_ms"), Bytes.toBytes(args[7]));
            put.addColumn(TIME, Bytes.toBytes("elapsed_ms"), Bytes.toBytes(args[8]));
            put.addColumn(RESOURCE, Bytes.toBytes("vcore_seconds"), Bytes.toBytes(args[9]));
            put.addColumn(RESOURCE, Bytes.toBytes("memory_mb_seconds"), Bytes.toBytes(args[10]));
            put.addColumn(RESOURCE, Bytes.toBytes("map_tasks"), Bytes.toBytes(args[11]));
            put.addColumn(RESOURCE, Bytes.toBytes("reduce_tasks"), Bytes.toBytes(args[12]));
            put.addColumn(RESOURCE, Bytes.toBytes("containers"), Bytes.toBytes(args[13]));
            table.put(put);
        }
        System.out.println("PROJECT4_HBASE_PUT " + args[0] + " experiment=" + experiment);
    }
}
