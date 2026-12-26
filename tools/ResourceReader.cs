// Read a bounded RT_RCDATA resource from the release bytes. No LoadLibrary, process or plug-in.
using System;
using System.IO;
using System.Reflection.PortableExecutable;

public sealed class ReleaseResources : IDisposable {
    readonly PEReader pe;
    readonly byte[] table;

    public ReleaseResources(byte[] file) {
        pe = new PEReader(new MemoryStream(file, false));
        try {
            var resources = pe.PEHeaders.PEHeader.ResourceTableDirectory;
            if (resources.RelativeVirtualAddress <= 0 || resources.Size < 24 || resources.Size > 64*1024*1024)
                throw new InvalidDataException();
            table = Read(resources.RelativeVirtualAddress, resources.Size);
        } catch { pe.Dispose(); throw; }
    }
    byte[] Read(int rva, int size) {
        var data = pe.GetSectionData(rva);
        if (size < 1 || size > data.Length) throw new InvalidDataException();
        return data.GetReader(0, size).ReadBytes(size);
    }
    int Field(int offset) {
        if (offset < 0 || offset > table.Length - 4) throw new InvalidDataException();
        return BitConverter.ToInt32(table, offset);
    }
    int Find(int dir, int wanted) {
        checked {
            int counts = Field(dir + 12);
            int count = (counts & 65535) + (int)((uint)counts >> 16);
            if (count < 1 || count > 4096 || (wanted == -1 && count != 1)) throw new InvalidDataException();
            int result = -1;
            for (int i = 0; i < count; ++i) {
                int p = dir + 16 + i * 8;
                int id = Field(p);
                if (wanted != -1 && id != wanted) continue;
                int value = Field(p + 4);
                if (result >= 0 || (wanted == -1 ? (value < 0 || id < 0 || id > 65535) : value >= 0))
                    throw new InvalidDataException();
                result = value & int.MaxValue;
            }
            if (result <= 0) throw new InvalidDataException();
            return result;
        }
    }
    public byte[] Extract(int id) {
        if (id < 1 || id > 65535) throw new ArgumentOutOfRangeException();
        int entry = Find(Find(Find(0, 10), id), -1);
        int size = Field(checked(entry + 4));
        if (size < 1 || size > 8*1024*1024) throw new InvalidDataException();
        return Read(Field(entry), size);
    }
    public void Dispose() { pe.Dispose(); }
}
