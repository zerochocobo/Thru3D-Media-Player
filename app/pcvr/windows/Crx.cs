using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Text;

// The package format of the Edge and Chrome stores: a signed header, then an ordinary ZIP archive.
// The store hands packages out over plain HTTP, so nothing counts here but the signature: an extension's
// number is the digest of the key that signed it.
static class Crx {
    public const int MostFiles=20000;
    public const long MostBytes=256L*1024*1024;

    // The number an extension gets from its key.
    public static string Id(byte[] key) {
        using(var sha=SHA256.Create())return Letters(sha.ComputeHash(key));
    }
    static string Letters(byte[] digest) {
        return new string(digest.Take(16).SelectMany(b=>new[]{(char)('a'+(b>>4)),(char)('a'+(b&15))}).ToArray());
    }
    public static bool IsId(string text) {return text!=null && text.Length==32 && text.All(c=>c>='a' && c<='p');}

    // The key that signed this package as extension [id], and where its archive begins.
    public static byte[] Verify(byte[] file,string id,out int archive) {
        if(file.Length<12 || Encoding.ASCII.GetString(file,0,4)!="Cr24" || BitConverter.ToUInt32(file,4)!=3)throw new InvalidDataException("Not a package");
        uint size=BitConverter.ToUInt32(file,8);
        if(size>1024*1024 || 12+size>=file.Length)throw new InvalidDataException("Header size");
        archive=12+(int)size;
        var header=Fields(new ArraySegment<byte>(file,12,(int)size));
        var data=header.Where(f=>f.Key==10000).Select(f=>f.Value).Single();
        var named=Fields(data).Where(f=>f.Key==1).Select(f=>f.Value).Single();
        if(named.Count!=16 || Letters(Bytes(named))!=id)throw new InvalidDataException("Another extension");
        foreach(var proof in header.Where(f=>f.Key==2).Select(f=>Fields(f.Value))) {
            var key=Bytes(proof.Where(f=>f.Key==1).Select(f=>f.Value).Single());
            if(Id(key)!=id)continue;
            byte[] digest;
            using(var sha=SHA256.Create()) {
                var lead=Encoding.ASCII.GetBytes("CRX3 SignedData\0").Concat(BitConverter.GetBytes(data.Count)).ToArray();
                sha.TransformBlock(lead,0,lead.Length,null,0);
                sha.TransformBlock(data.Array,data.Offset,data.Count,null,0);
                sha.TransformFinalBlock(file,archive,file.Length-archive);
                digest=sha.Hash;
            }
            using(var rsa=new RSACryptoServiceProvider(new CspParameters(24))) { // the provider that knows SHA-256
                rsa.PersistKeyInCsp=false;
                rsa.ImportParameters(PublicKey(key));
                if(rsa.VerifyHash(digest,CryptoConfig.MapNameToOID("SHA256"),Bytes(proof.Where(f=>f.Key==2).Select(f=>f.Value).Single())))return key;
            }
            throw new InvalidDataException("Signature");
        }
        throw new InvalidDataException("Not signed by its own key");
    }
    static byte[] Bytes(ArraySegment<byte> part) {
        var copy=new byte[part.Count];
        Buffer.BlockCopy(part.Array,part.Offset,copy,0,part.Count);
        return copy;
    }
    // The length-delimited fields of one protobuf message.
    static List<KeyValuePair<int,ArraySegment<byte>>> Fields(ArraySegment<byte> message) {
        var found=new List<KeyValuePair<int,ArraySegment<byte>>>();
        int at=message.Offset,end=message.Offset+message.Count;
        while(at<end) {
            ulong tag=Varint(message.Array,ref at,end);
            if((tag&7)!=2 || tag>>3>int.MaxValue)throw new InvalidDataException("Header field");
            ulong length=Varint(message.Array,ref at,end);
            if(length>(ulong)(end-at))throw new InvalidDataException("Header length");
            found.Add(new KeyValuePair<int,ArraySegment<byte>>((int)(tag>>3),new ArraySegment<byte>(message.Array,at,(int)length)));
            at+=(int)length;
        }
        return found;
    }
    static ulong Varint(byte[] data,ref int at,int end) {
        ulong value=0;
        for(int shift=0;shift<64;shift+=7) {
            if(at>=end)break;
            byte next=data[at++];
            value|=(ulong)(next&127)<<shift;
            if(next<128)return value;
        }
        throw new InvalidDataException("Header number");
    }
    // SubjectPublicKeyInfo of an RSA key.
    static RSAParameters PublicKey(byte[] key) {
        int at=0,end=key.Length;
        Enter(key,0x30,ref at,ref end);
        int skip=at,after=end;
        Enter(key,0x30,ref skip,ref after);
        at=after;
        Enter(key,0x03,ref at,ref end);
        at++; // unused bits
        Enter(key,0x30,ref at,ref end);
        return new RSAParameters{Modulus=Number(key,ref at,end),Exponent=Number(key,ref at,end)};
    }
    static void Enter(byte[] data,byte kind,ref int at,ref int end) {
        if(at+2>end || data[at++]!=kind)throw new InvalidDataException("Key");
        int length=data[at++];
        if(length>127) {
            int digits=length&127;
            if(digits>3 || at+digits>end)throw new InvalidDataException("Key");
            for(length=0;digits>0;digits--)length=length<<8|data[at++];
        }
        if(length>end-at)throw new InvalidDataException("Key");
        end=at+length;
    }
    static byte[] Number(byte[] data,ref int at,int end) {
        int stop=end;
        Enter(data,0x02,ref at,ref stop);
        while(at<stop-1 && data[at]==0)at++;
        var value=new byte[stop-at];
        Buffer.BlockCopy(data,at,value,0,value.Length);
        at=stop;
        return value;
    }

    // Chrome writes _metadata itself, and refuses a folder that comes with one.
    public static bool Kept(string name) {return !name.Split('/')[0].Equals("_metadata",StringComparison.OrdinalIgnoreCase);}
    public static void Unpack(byte[] file,int archive,string folder) {
        string root=Path.GetFullPath(folder)+"\\";
        long left=MostBytes;
        using(var zip=new ZipArchive(new MemoryStream(file,archive,file.Length-archive,false))) {
            if(zip.Entries.Count>MostFiles)throw new InvalidDataException("Too many files");
            foreach(var entry in zip.Entries) {
                string name=entry.FullName.Replace('\\','/');
                if(!Kept(name))continue;
                // Names that Windows reads as another folder, drive, stream or device never reach the disk.
                if(name.StartsWith("/") || name.Split('/').Any(p=>p==".." || p.IndexOfAny(Path.GetInvalidFileNameChars())>=0))throw new InvalidDataException("File name");
                string path=Path.GetFullPath(root+name);
                if(!path.StartsWith(root,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("File name");
                if(name.EndsWith("/")){Directory.CreateDirectory(path);continue;}
                Directory.CreateDirectory(Path.GetDirectoryName(path));
                using(var from=entry.Open())
                using(var to=new FileStream(path,FileMode.CreateNew,FileAccess.Write)) {
                    // The size a ZIP states need not be the size it has.
                    var block=new byte[65536];
                    for(int got;(got=from.Read(block,0,block.Length))>0;) {
                        if((left-=got)<0)throw new InvalidDataException("Too large");
                        to.Write(block,0,got);
                    }
                }
            }
        }
    }
}
