package android.util;

import java.util.regex.Pattern;

/**
 * android.util.Patterns for unit tests on the JVM, with the patterns a phone has.
 *
 * The android.jar that unit tests run against has this class with every field
 * null. Utils.isValidUrl then throws on its first line and answers false, so on
 * the JVM every host name reads as invalid: the tunnel refuses a door whose
 * address is a name, and a TLS door with no sni never falls back to the
 * server's name. A phone does both. This class comes before that jar on the
 * unit tests' class path, so tests see what a phone sees.
 *
 * It holds the three patterns the app reads (Utils.isValidUrl). They accept
 * what the platform's accept:
 *
 * - IP_ADDRESS: a dotted IPv4 address.
 * - DOMAIN_NAME: labels of letters, digits and non-ASCII letters (with '-' and
 *   '_' inside a label, up to 63 characters), then a top-level label of 2 to 63
 *   letters or a punycode one ("xn--..."); or an IPv4 address.
 * - WEB_URL: a DOMAIN_NAME with an optional http, https, rtsp or ftp scheme,
 *   user info, port, and path or query.
 */
public final class Patterns {
    private Patterns() {
    }

    private static final String OCTET_FIRST = "(25[0-5]|2[0-4][0-9]|[0-1][0-9]{2}|[1-9][0-9]|[1-9])";
    private static final String OCTET_MIDDLE = "(25[0-5]|2[0-4][0-9]|[0-1][0-9]{2}|[1-9][0-9]|[1-9]|0)";
    private static final String OCTET_LAST = "(25[0-5]|2[0-4][0-9]|[0-1][0-9]{2}|[1-9][0-9]|[0-9])";
    private static final String IPV4 =
        "(" + OCTET_FIRST + "\\." + OCTET_MIDDLE + "\\." + OCTET_MIDDLE + "\\." + OCTET_LAST + ")";

    /** Letters outside ASCII that a label may hold (RFC 3987), without the spaces. */
    private static final String NON_ASCII = "\\u00A0-\\uD7FF\\uF900-\\uFDCF\\uFDF0-\\uFFEF";
    private static final String LABEL_CHAR = "a-zA-Z0-9" + NON_ASCII;
    private static final String TLD_CHAR = "a-zA-Z" + NON_ASCII;
    private static final String LABEL =
        "[" + LABEL_CHAR + "](?:[" + LABEL_CHAR + "_\\-]{0,61}[" + LABEL_CHAR + "]){0,1}";
    private static final String TLD = "(xn\\-\\-[\\w\\-]{0,58}\\w|[" + TLD_CHAR + "]{2,63})";
    private static final String HOST = "(" + LABEL + "\\.)+" + TLD;
    private static final String DOMAIN = "(" + HOST + "|" + IPV4 + ")";

    private static final String SCHEME = "(?i:http|https|rtsp|ftp)://";
    private static final String USER_CHAR = "(?:[a-zA-Z0-9\\$\\-\\_\\.\\+\\!\\*\\'\\(\\)\\,\\;\\?\\&\\=]|(?:\\%[a-fA-F0-9]{2}))";
    private static final String USER_INFO = USER_CHAR + "{1,64}(?:\\:" + USER_CHAR + "{1,25})?\\@";
    private static final String PORT = "\\:\\d{1,5}";
    private static final String PATH = "[/\\?](?:(?:[" + LABEL_CHAR
        + ";/\\?:@&=#~\\-\\.\\+!\\*'\\(\\),_\\$])|(?:%[a-fA-F0-9]{2}))*";

    public static final Pattern IP_ADDRESS = Pattern.compile(IPV4);

    public static final Pattern DOMAIN_NAME = Pattern.compile(DOMAIN);

    public static final Pattern WEB_URL = Pattern.compile(
        "(((?:" + SCHEME + "(?:" + USER_INFO + ")?)?(?:" + DOMAIN + ")(?:" + PORT + ")?)(" + PATH + ")?(?:\\b|$|^))");
}
