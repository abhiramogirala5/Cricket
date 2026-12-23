import com.gullyumpire.gully_umpire.CricketDetector;
import java.io.*;
import java.nio.file.*;
import java.util.Arrays;

/** Run the Android preprocessor, graph and box decoder unchanged on a desktop JVM. */
public class CheckCricketDetector {
    public static void main(String[] args) throws Exception {
        try (CricketDetector engine = new CricketDetector(Files.readAllBytes(Paths.get(args[0])));
             DataInputStream input = new DataInputStream(new BufferedInputStream(new FileInputStream(args[1])))) {
            int width = input.readInt(), height = input.readInt(), rotation = input.readInt();
            boolean color = input.readInt() == 1;
            byte[] plane = new byte[width * height * (color ? 3 : 2) / 2];
            while (input.read() == 1) {
                input.readFully(plane);
                System.out.println(Arrays.toString(engine.detect(plane, width, height, width, rotation, color)));
            }
        }
    }
}
