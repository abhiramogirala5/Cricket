package com.gullyumpire.gully_umpire;

/** Model input is a packed Y plane or NV21. Result is zero to six upright x,y,diameter,score tuples. */
public interface BallEngine extends AutoCloseable {
    double[] detect(byte[] image, int width, int height, int stride, int rotation, boolean color)
        throws Exception;
}
