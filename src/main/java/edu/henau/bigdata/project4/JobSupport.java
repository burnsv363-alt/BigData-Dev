package edu.henau.bigdata.project4;

import org.apache.hadoop.conf.Configuration;
import org.apache.hadoop.fs.Path;
import org.apache.hadoop.io.LongWritable;
import org.apache.hadoop.io.Text;
import org.apache.hadoop.mapreduce.Job;
import org.apache.hadoop.mapreduce.Mapper;
import org.apache.hadoop.mapreduce.lib.input.FileInputFormat;
import org.apache.hadoop.mapreduce.lib.output.FileOutputFormat;
import org.apache.hadoop.mapreduce.lib.reduce.LongSumReducer;

import java.io.IOException;

/** Shared MapReduce job configuration helper for Project 4 jobs. */
public final class JobSupport {
    public static final long DEFAULT_SPLIT_MAX_BYTES = 4L * 1024 * 1024;
    public static final String DEFAULT_QUEUE = "mr";

    private JobSupport() {
    }

    public static Job createCountJob(
            Configuration baseConf,
            String jobName,
            Class<?> driverClass,
            Class<? extends Mapper> mapperClass,
            String inputPath,
            String outputPath) throws IOException {
        Configuration conf = baseConf == null ? new Configuration() : new Configuration(baseConf);
        String queue = conf.get("mapreduce.job.queuename");
        if (queue == null || queue.trim().isEmpty()) {
            conf.set("mapreduce.job.queuename", DEFAULT_QUEUE);
        }
        String splitMax = conf.get("mapreduce.input.fileinputformat.split.maxsize");
        if (splitMax == null || splitMax.trim().isEmpty()) {
            conf.setLong("mapreduce.input.fileinputformat.split.maxsize", DEFAULT_SPLIT_MAX_BYTES);
        }

        Job job = Job.getInstance(conf, jobName);
        job.setJarByClass(driverClass);
        job.setMapperClass(mapperClass);
        job.setCombinerClass(LongSumReducer.class);
        job.setReducerClass(LongSumReducer.class);
        job.setOutputKeyClass(Text.class);
        job.setOutputValueClass(LongWritable.class);
        job.setNumReduceTasks(1);
        FileInputFormat.addInputPath(job, new Path(inputPath));
        FileOutputFormat.setOutputPath(job, new Path(outputPath));
        return job;
    }
}
