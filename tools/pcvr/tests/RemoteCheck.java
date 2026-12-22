// Run with the same staged services.jar used by native-image. No JNI or network.
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import org.vrpassthroughplayer.plugin.PcGamepad;
import org.vrpassthroughplayer.plugin.PcXml;

class RemoteCheck {
    static void expect(boolean value) {
        if (!value) throw new AssertionError("PCVR remote protocol check");
    }
    public static void main(String[] args) {
        var sent=new ArrayList<Integer>();
        var pad=new PcGamepad((op,buttons,lt,rt,x,y,rx,ry)->{
            sent.add(op);
            return 0;
        });
        pad.device(0,true);
        pad.key(0,4096,true,101,false);
        pad.axes(0,0,0,0,0,1,0,0,0);
        pad.request(true);
        expect(pad.poll(102)==3 && sent.isEmpty());
        pad.key(0,4096,false,103,false);
        expect(pad.poll(104)==3 && sent.isEmpty());
        pad.axes(0,0,0,0,0,0,0,0,0);
        expect(pad.poll(105)==2 && sent.get(0)==1);
        pad.key(0,64,true,106,false);
        pad.key(0,128,true,107,false);
        expect(pad.poll(1106)==2 && pad.poll(1107)==1 && sent.getLast()==0);
        pad.request(true);
        expect(pad.poll(1108)==3);
        pad.device(0,false);
        expect(pad.poll(1109)==0);
        var xml=new PcXml(("<root status_code=\"200\"><App><AppTitle>One &amp; Two</AppTitle>"+
                           "<ID>3</ID></App></root>").getBytes(StandardCharsets.UTF_8));
        expect(xml.next()==1 && xml.getDepth()==1 && xml.getAttributeValue(null,"status_code").equals("200"));
        expect(xml.next()==1 && xml.getDepth()==2 && xml.getName().equals("App"));
        expect(xml.next()==1 && xml.getDepth()==3 && xml.getName().equals("AppTitle"));
        expect(xml.next()==4 && xml.getText().equals("One & Two"));
        while (xml.next()!=8) {}
        expect(xml.getDepth()==0);
        boolean denied=false;
        try {
            var invalid=new PcXml("<!DOCTYPE root><root/>".getBytes(StandardCharsets.UTF_8));
            while (invalid.next()!=8) {}
        } catch (Exception e) { denied=true; }
        expect(denied);
        System.out.println("PCVR_REMOTE neutral handover, release, unplug, XML and DTD checks passed");
    }
}
