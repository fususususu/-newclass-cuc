// Run with JDK 17 and the Android SDK's lib/apksigner.jar on the classpath.
// zipalign -z changes the ZIP layout, so the APK must be signed again.
import com.android.apksig.ApkSigner;
import com.android.apksig.ApkVerifier;
import com.android.apksig.KeyConfig;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.cert.X509Certificate;
import java.util.Arrays;
import java.util.List;
import java.util.Properties;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

class SignCompactApk {
    private static List<X509Certificate> certificates(Path apk) throws Exception {
        var result = new ApkVerifier.Builder(apk.toFile()).build().verify();
        if (!result.isVerified()) {
            throw new IOException("APK signature verification failed: " + apk);
        }
        return result.getSignerCertificates();
    }

    private static void checkUniversalApk(Path apk) throws IOException {
        try (var zip = new ZipFile(apk.toFile())) {
            for (String abi : List.of("armeabi-v7a", "arm64-v8a", "x86_64")) {
                for (String lib : List.of("libapp", "libflutter", "libonnxruntime", "libonnxruntime4j_jni")) {
                    String name = "lib/" + abi + "/" + lib + ".so";
                    var entry = zip.getEntry(name);
                    if (entry == null || entry.getSize() == 0 || entry.getMethod() != ZipEntry.DEFLATED) {
                        throw new IOException("Missing or uncompressed native library: " + name);
                    }
                }
            }
            for (String name : List.of("assets/captcha/charset.txt", "assets/captcha/ddddocr.onnx")) {
                var entry = zip.getEntry(name);
                if (entry == null || entry.getSize() == 0) {
                    throw new IOException("Missing offline OCR asset: " + name);
                }
            }
        }
    }

    private static void checkContents(Path original, Path candidate) throws IOException {
        try (var source = new ZipFile(original.toFile()); var optimized = new ZipFile(candidate.toFile())) {
            if (source.size() != optimized.size()) {
                throw new IOException("APK entry count changed");
            }
            for (var entries = source.entries(); entries.hasMoreElements();) {
                var entry = entries.nextElement();
                var other = optimized.getEntry(entry.getName());
                if (other == null || entry.getSize() != other.getSize()
                        || entry.getMethod() != other.getMethod()) {
                    throw new IOException("Missing or repackaged entry: " + entry.getName());
                }
                try (var a = source.getInputStream(entry); var b = optimized.getInputStream(other)) {
                    if (!Arrays.equals(a.readAllBytes(), b.readAllBytes())) {
                        throw new IOException("APK contents changed: " + entry.getName());
                    }
                }
            }
        }
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 3) {
            throw new IllegalArgumentException("Expected original.apk aligned.apk output.apk");
        }
        var original = Path.of(args[0]);
        var aligned = Path.of(args[1]);
        var output = Path.of(args[2]);
        var expected = certificates(original);
        checkUniversalApk(original);
        checkContents(original, aligned);

        // Use the same private configuration as Gradle, without passing passwords to the shell.
        var config = Path.of("android/app/key.properties");
        var properties = new Properties();
        try (var in = Files.newInputStream(config)) {
            properties.load(in);
        }
        var file = config.resolveSibling(properties.getProperty("storeFile"));
        var store = KeyStore.getInstance(file.toFile(), properties.getProperty("storePassword").toCharArray());
        var alias = properties.getProperty("keyAlias");
        var cert = (X509Certificate) store.getCertificate(alias);
        if (!expected.equals(List.of(cert))) {
            throw new IOException("Signing key does not match the original APK");
        }
        var key = (PrivateKey) store.getKey(alias, properties.getProperty("keyPassword").toCharArray());
        var signer = new ApkSigner.SignerConfig.Builder("newclass", new KeyConfig.Jca(key), expected).build();
        new ApkSigner.Builder(List.of(signer))
                .setInputApk(aligned.toFile())
                .setOutputApk(output.toFile())
                .setV1SigningEnabled(false) // minSdk 26 supports APK Signature Scheme v2.
                .setV4SigningEnabled(false)
                .build().sign();
        if (!expected.equals(certificates(output))) {
            throw new IOException("APK signing certificate changed");
        }
        checkContents(original, output);
        System.out.printf("Verified universal APK: %,d -> %,d bytes%n", Files.size(original), Files.size(output));
    }
}
