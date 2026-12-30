package com.digitaldisconnections.fieldscribe;

import java.io.*;
import org.junit.Test;
import static org.junit.Assert.*;

public class WaveTest {
    int locate(byte[] b)throws IOException{return Wave.locate(new DataInputStream(new ByteArrayInputStream(b)));}
    @Test public void headerRoundTrip()throws IOException{assertEquals(32000,locate(Wave.header(32000)));}
    @Test(expected=IOException.class) public void invalidRate()throws IOException{
        byte[] b=Wave.header(20);b[24]=0;locate(b);
    }
    @Test(expected=IOException.class) public void oversized()throws IOException{locate(Wave.header(Wave.MAX+2));}
    @Test(expected=IOException.class) public void truncated()throws IOException{
        File f=File.createTempFile("field","wav");
        try{Wave.copy(new ByteArrayInputStream(Wave.header(100)),f);}finally{f.delete();}
    }
}
