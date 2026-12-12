package edu.henau.bigdata.project4;

import org.apache.hadoop.conf.Configured;
import org.apache.hadoop.fs.Path;
import org.apache.hadoop.io.LongWritable;
import org.apache.hadoop.io.Text;
import org.apache.hadoop.mapreduce.Job;
import org.apache.hadoop.mapreduce.Mapper;
import org.apache.hadoop.mapreduce.lib.input.FileInputFormat;
import org.apache.hadoop.mapreduce.lib.output.FileOutputFormat;
import org.apache.hadoop.mapreduce.lib.reduce.LongSumReducer;
import org.apache.hadoop.util.Tool;
import org.apache.hadoop.util.ToolRunner;

import java.io.IOException;

/** Job 1, queue mr: drop lines that are not access-log records, count HTTP status codes. */
public class StatusCountJob extends Configured implements Tool {
    public static final String BAD_LINE = "BAD_LINE";
    public static final String OK_LINE = "OK_LINE";

    public static class StatusMapper extends Mapper<LongWritable, Text, Text, LongWritable> {
        private static final LongWritable ONE = new LongWritable(1);
        private final Text status = new Text();

        @Override
        protected void map(LongWritable key, Text value, Context context) throws IOException, InterruptedException {
            ParsedLine line = LogParser.parse(value.toString());
            if (line == null) {
                context.getCounter("project4", BAD_LINE).increment(1);
                return;
            }
            context.getCounter("project4", OK_LINE).increment(1);
            status.set(line.status);
            context.write(status, ONE);
        }
    }

    @Override
    public int run(String[] args) throws Exception {
        if (args.length != 2) {
            System.err.println("Usage: StatusCountJob <input> <output>");
            return 2;
        }
        Job job = Job.getInstance(getConf(), "mr_status");
        job.setJarByClass(StatusCountJob.class);
        job.setMapperClass(StatusMapper.class);
        job.setReducerClass(LongSumReducer.class);
        job.setCombinerClass(LongSumReducer.class);
        job.setOutputKeyClass(Text.class);
        job.setOutputValueClass(LongWritable.class);
        job.setNumReduceTasks(1);
        job.getConfiguration().set("mapreduce.job.queuename", "mr");
        job.getConfiguration().setLong("mapreduce.input.fileinputformat.split.maxsize", 8L * 1024 * 1024);
        FileInputFormat.addInputPath(job, new Path(args[0]));
        FileOutputFormat.setOutputPath(job, new Path(args[1]));
        boolean ok = job.waitForCompletion(true);
        if (ok) {
            long bad = job.getCounters().findCounter("project4", BAD_LINE).getValue();
            long good = job.getCounters().findCounter("project4", OK_LINE).getValue();
            System.out.println("PROJECT4_COUNTER ok_line=" + good + " bad_line=" + bad);
        }
        return ok ? 0 : 1;
    }

    public static void main(String[] args) throws Exception {
        System.exit(ToolRunner.run(new StatusCountJob(), args));
    }
}
