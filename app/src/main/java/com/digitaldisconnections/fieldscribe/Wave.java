package com.digitaldisconnections.fieldscribe;

import java.io.*;
import java.nio.*;
import java.util.Arrays;

final class Wave {
    static final int MAX = 32000 * 60 * 120;
    static byte[] header(int bytes) {
        return ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
            .putInt(0x46464952).putInt(36+bytes).putInt(0x45564157).putInt(0x20746d66)
            .putInt(16).putShort((short)1).putShort((short)1).putInt(16000).putInt(32000)
            .putShort((short)2).putShort((short)16).putInt(0x61746164).putInt(bytes).array();
    }

    static int locate(DataInputStream in) throws IOException {
        byte[] test=header(0);
        if(in.readInt()!=0x52494646) throw new IOException();
        in.readInt();
        if(in.readInt()!=0x57415645) throw new IOException();
        boolean ok=false;
        for(int left=1048576;left>0;) {
            int chunk=in.readInt(), size=Integer.reverseBytes(in.readInt());
            if(size<0) throw new IOException();
            if(chunk==0x64617461 && ok && size>0 && size<=MAX && size%2==0) return size;
            if(size>left) break;
            left-=size+8;
            if(chunk==0x666d7420 && size>=16){
                byte[] fmt=new byte[16];
                in.readFully(fmt);
                ok=Arrays.equals(fmt,Arrays.copyOfRange(test,20,36));
                size-=16;
            }
            int skip=size+(size&1);
            if(in.skipBytes(skip)!=skip) break;
        }
        throw new IOException();
    }

    // MediaExtractor may accept the playable prefix of a truncated RIFF or M4A.
    static void checkContainer(File file) throws IOException {
        try (RandomAccessFile in = new RandomAccessFile(file, "r")) {
            long length = in.length();
            if (length < 12) throw new IOException();
            int first = in.readInt(), second = in.readInt();
            if (first == 0x52494646) { // RIFF
                long end = Integer.toUnsignedLong(Integer.reverseBytes(second)) + 8;
                if (end > length || in.readInt() != 0x57415645) throw new IOException();
                boolean data = false;
                for (int count = 0; in.getFilePointer() < end; count++) {
                    if (count > 65536) throw new IOException();
                    int tag = in.readInt();
                    long size = Integer.toUnsignedLong(Integer.reverseBytes(in.readInt()));
                    long next = in.getFilePointer() + size + (size & 1);
                    if (next > end) throw new IOException();
                    if (tag == 0x64617461 && size > 0) data = true;
                    in.seek(next);
                }
                if (!data) throw new IOException();
            } else if (second == 0x66747970) { // ISO BMFF ftyp
                long offset = 0;
                for (int count = 0; offset < length; count++) {
                    if (count > 65536) throw new IOException();
                    in.seek(offset);
                    long size = Integer.toUnsignedLong(in.readInt());
                    in.readInt();
                    if (size == 0) break;
                    if (size == 1) size = in.readLong();
                    if (size < in.getFilePointer() - offset || size > length - offset) throw new IOException();
                    offset += size;
                }
            }
        }
    }

    static void copy(InputStream source,File tmp) throws IOException {
        try(DataInputStream in=new DataInputStream(new BufferedInputStream(source));
            FileOutputStream out=new FileOutputStream(tmp)){
            int left=locate(in);
            out.write(header(left));
            byte[] buffer=new byte[16384];
            while(left>0){
                int count=Math.min(left,buffer.length);
                in.readFully(buffer,0,count);
                out.write(buffer,0,count);
                left-=count;
            }
        }
    }
}
