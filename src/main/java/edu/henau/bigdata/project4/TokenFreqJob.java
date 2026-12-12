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

/**
 * Job 2, queue mr. The trace has no search keywords. The counted token is the
 * file extension after the query string is removed. Map-coordinate queries are ignored.
 */
public class TokenFreqJob extends Configured implements Tool {
    public static class TokenMapper extends Mapper<LongWritable, Text, Text, LongWritable> {
        private static final LongWritable ONE = new LongWritable(1);
        private final Text token = new Text();

        @Override
        protected void map(LongWritable key, Text value, Context context) throws IOException, InterruptedException {
            ParsedLine line = LogParser.parse(value.toString());
            if (line == null) {
                context.getCounter("project4", "BAD_LINE").increment(1);
                return;
            }
            String ext = LogParser.extensionToken(line.path);
            if (ext == null) {
                context.getCounter("project4", "NO_EXTENSION").increment(1);
                return;
            }
            token.set(ext);
            context.write(token, ONE);
        }
    }

    @Override
    public int run(String[] args) throws Exception {
        if (args.length != 2) {
            System.err.println("Usage: TokenFreqJob <input> <output>");
            return 2;
        }
        Job job = Job.getInstance(getConf(), "mr_token");
        job.setJarByClass(TokenFreqJob.class);
        job.setMapperClass(TokenMapper.class);
        job.setReducerClass(LongSumReducer.class);
        job.setCombinerClass(LongSumReducer.class);
        job.setOutputKeyClass(Text.class);
        job.setOutputValueClass(LongWritable.class);
        job.setNumReduceTasks(1);
        job.getConfiguration().set("mapreduce.job.queuename", "mr");
        job.getConfiguration().setLong("mapreduce.input.fileinputformat.split.maxsize", 8L * 1024 * 1024);
        FileInputFormat.addInputPath(job, new Path(args[0]));
        FileOutputFormat.setOutputPath(job, new Path(args[1]));
        return job.waitForCompletion(true) ? 0 : 1;
    }

    public static void main(String[] args) throws Exception {
        System.exit(ToolRunner.run(new TokenFreqJob(), args));
    }
}
