package edu.henau.bigdata.project4;

/** One Calgary-HTTP request that matched the published access-log shape. */
public final class ParsedLine {
    public final String host;
    public final String day;
    public final String month;
    public final String year;
    public final String path;
    public final String status;

    public ParsedLine(String host, String day, String month, String year, String path, String status) {
        this.host = host;
        this.day = day;
        this.month = month;
        this.year = year;
        this.path = path;
        this.status = status;
    }

    /** yyyy-MM-dd using the English month abbreviation in the file, not the JVM locale. */
    public String date() {
        return year + "-" + LogParser.monthNumber(month) + "-" + day;
    }
}
