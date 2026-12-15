package edu.henau.bigdata.project4;

import org.apache.hadoop.conf.Configured;
import org.apache.hadoop.io.LongWritable;
import org.apache.hadoop.io.Text;
import org.apache.hadoop.mapreduce.Job;
import org.apache.hadoop.mapreduce.Mapper;
import org.apache.hadoop.util.Tool;
import org.apache.hadoop.util.ToolRunner;

import java.io.IOException;

/**
 * Job 3, queue mr. Paths are bare filenames, not directories.
 * Clients are only the publisher's local/remote labels, not IP addresses.
 */
public class PathClientJob extends Configured implements Tool {
    public static class PathClientMapper extends Mapper<LongWritable, Text, Text, LongWritable> {
        private static final LongWritable ONE = new LongWritable(1);
        private final Text keyOut = new Text();

        @Override
        protected void map(LongWritable key, Text value, Context context) throws IOException, InterruptedException {
            ParsedLine line = LogParser.parse(value.toString());
            if (line == null) {
                context.getCounter("project4", "BAD_LINE").increment(1);
                return;
            }
            keyOut.set("C\t" + LogParser.clientClass(line.host));
            context.write(keyOut, ONE);
            keyOut.set("P\t" + LogParser.barePath(line.path));
            context.write(keyOut, ONE);
        }
    }

    @Override
    public int run(String[] args) throws Exception {
        if (args.length != 2) {
            System.err.println("Usage: PathClientJob <input> <output>");
            return 2;
        }
        Job job = JobSupport.createCountJob(
                getConf(),
                "mr_path_client",
                PathClientJob.class,
                PathClientMapper.class,
                args[0],
                args[1]);
        return job.waitForCompletion(true) ? 0 : 1;
    }

    public static void main(String[] args) throws Exception {
        System.exit(ToolRunner.run(new PathClientJob(), args));
    }
}
