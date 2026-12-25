-- Windows, from C# that PowerShell compiles in memory. SECONDS and RESOURCE
-- are filled in by samplers.lua. Keep these scripts plain ASCII.
local M = {}

local HEAD = [==[
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
trap { [Console]::Error.WriteLine("$_"); exit 1 }
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Diagnostics;
using System.Globalization; using System.IO;
using System.Net.NetworkInformation; using System.Runtime.InteropServices;
using System.Text; using System.Threading;
public static class RexVitals {
  static StreamWriter output = new StreamWriter(
    Console.OpenStandardOutput(), new UTF8Encoding(false)) { NewLine = "\n" };
  static void Print(string format, params object[] values) {
    output.WriteLine(
      String.Format(CultureInfo.InvariantCulture, format, values));
  }
]==]

-- Graphics cards of every make, from the same kernel calls that Task Manager
-- uses. Windows' GPU counters would be simpler, but need an administrator.
local GPU = [==[
  [StructLayout(LayoutKind.Sequential)] struct Adapters {
    public uint Count; public IntPtr List;
  }
  [StructLayout(LayoutKind.Sequential, Pack = 4)] struct Adapter {
    public uint Handle; public long Id; public uint Sources, Precise;
  }
  [StructLayout(LayoutKind.Sequential)] struct AdapterQuery {
    public uint Handle, Kind; public IntPtr Data; public uint Size;
  }
  [DllImport("gdi32.dll")] static extern int D3DKMTEnumAdapters2(
    ref Adapters adapters);
  [DllImport("gdi32.dll")] static extern int D3DKMTQueryAdapterInfo(
    ref AdapterQuery query);
  [DllImport("gdi32.dll")] static extern int D3DKMTCloseAdapter(
    ref uint handle);
  [DllImport("gdi32.dll")] static extern int D3DKMTQueryStatistics(
    byte[] query);

  // D3DKMT_QUERYSTATISTICS: a kind, an adapter, a process, 776 bytes of
  // answer, and the number of the segment or node asked about.
  static byte[] Ask(int kind, long adapter, IntPtr process, uint number) {
    var query = new byte[808];
    BitConverter.GetBytes(kind).CopyTo(query, 0);
    BitConverter.GetBytes(adapter).CopyTo(query, 4);
    BitConverter.GetBytes(process.ToInt64()).CopyTo(query, 16);
    BitConverter.GetBytes(number).CopyTo(query, 800);
    return D3DKMTQueryStatistics(query) == 0 ? query : null;
  }
  static long Long(byte[] answer, int at) {
    return BitConverter.ToInt64(answer, 24 + at);
  }

  class Card {
    public long Id; public string Name; public uint Segments, Nodes;
    public List<uint> Local = new List<uint>(); public long Total;
  }
  static List<Card> Cards() {
    var found = new List<Card>();
    var all = new Adapters { Count = 32 };
    all.List = Marshal.AllocHGlobal(32 * 20);
    IntPtr text = Marshal.AllocHGlobal(2080);
    try {
      if (D3DKMTEnumAdapters2(ref all) != 0) return found;
      for (int i = 0; i < all.Count; i++) {
        var one = (Adapter)Marshal.PtrToStructure(
          new IntPtr(all.List.ToInt64() + i * 20), typeof(Adapter));
        var query = new AdapterQuery {
          Handle = one.Handle, Kind = 8, Data = text, Size = 2080 };
        string name = D3DKMTQueryAdapterInfo(ref query) == 0
          ? Marshal.PtrToStringUni(text) : null;
        D3DKMTCloseAdapter(ref one.Handle);
        var answer = Ask(0, one.Id, IntPtr.Zero, 0);
        // Virtual displays have no name, and repeat the card they draw on.
        if (answer == null || String.IsNullOrEmpty(name)) continue;
        var card = new Card { Id = one.Id, Name = name,
          Segments = BitConverter.ToUInt32(answer, 24),
          Nodes = BitConverter.ToUInt32(answer, 28) };
        for (uint s = 0; s < card.Segments; s++) {
          answer = Ask(3, card.Id, IntPtr.Zero, s);
          // The others are main memory that the card may borrow.
          if (answer == null || BitConverter.ToInt32(answer, 64) != 0)
            continue;
          card.Local.Add(s); card.Total += Long(answer, 0);
        }
        if (card.Total > 0) found.Add(card);
      }
    } finally { Marshal.FreeHGlobal(all.List); Marshal.FreeHGlobal(text); }
    return found;
  }

  // The time that each part of a card was busy, for a process or for all.
  static long[] Busy(Card card, IntPtr process) {
    var times = new long[card.Nodes];
    for (uint n = 0; n < card.Nodes; n++) {
      var answer = Ask(process == IntPtr.Zero ? 5 : 6, card.Id, process, n);
      if (answer != null) times[n] = Long(answer, 0);
    }
    return times;
  }
  // How busy the busiest part was since last time, in percent.
  static double Most(long[] before, long[] now, double spent) {
    double most = 0;
    if (before != null && before.Length == now.Length && spent > 0)
      for (int n = 0; n < now.Length; n++)
        most = Math.Max(most, 100 * (now[n] - before[n]) / spent);
    return Math.Min(100, most);
  }
  static double Now() {
    return Stopwatch.GetTimestamp() * 1e7 / Stopwatch.Frequency;
  }
]==]

M.reading = HEAD .. GPU .. [==[
  [StructLayout(LayoutKind.Sequential)] struct Memory {
    public uint Size, Load; public ulong Total, Free, a, b, c, d, e;
  }
  [DllImport("kernel32.dll")] static extern bool GetSystemTimes(
    out long idle, out long kernel, out long user);
  [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx(
    ref Memory memory);
  [DllImport("kernel32.dll")] static extern ulong GetTickCount64();

  public static void Run(int seconds) {
    var last = new Dictionary<int, double>(); var closed = new HashSet<int>();
    long lastIdle = 0, lastTotal = 0; int cores = Environment.ProcessorCount;
    var cards = Cards(); var busy = new long[cards.Count][]; double asked = 0;
    for (int wait = 700;; wait = seconds * 1000) {
      long idle, kernel, user;
      GetSystemTimes(out idle, out kernel, out user);
      long total = kernel + user; // kernel time includes idle time
      long spent = lastTotal == 0 ? 0 : total - lastTotal;
      Print("host\t{0}\t{1}\t{2}",
        Environment.MachineName, cores, GetTickCount64() / 1000);
      if (spent > 0) Print("cpu\t{0:0.0}",
        100.0 * (1 - (double)(idle - lastIdle) / spent));

      var memory = new Memory();
      memory.Size = (uint)Marshal.SizeOf(typeof(Memory));
      if (GlobalMemoryStatusEx(ref memory))
        Print("mem\t{0}\t{1}", memory.Total - memory.Free, memory.Total);
      try {
        var drive = new DriveInfo(
          Path.GetPathRoot(Environment.SystemDirectory));
        Print("disk\t{0}\t{1}\t{2}", drive.Name.TrimEnd('\\'),
          drive.TotalSize - drive.TotalFreeSpace, drive.TotalSize);
      } catch (IOException) { }

      long received = 0, sent = 0;
      foreach (var link in NetworkInterface.GetAllNetworkInterfaces()) {
        try {
          if (link.OperationalStatus != OperationalStatus.Up) continue;
          if (link.GetIPProperties().GatewayAddresses.Count == 0) continue;
          var count = link.GetIPStatistics();
          received += count.BytesReceived; sent += count.BytesSent;
        } catch (NetworkInformationException) { }
      }
      Print("net\t{0}\t{1}", received, sent);

      double at = Now();
      for (int i = 0; i < cards.Count; i++) {
        var times = Busy(cards[i], IntPtr.Zero); long used = 0;
        foreach (uint s in cards[i].Local) {
          var answer = Ask(3, cards[i].Id, IntPtr.Zero, s);
          if (answer != null) used += Long(answer, 16);
        }
        Print("gpu\t{0}\t{1:0}\t{2}\t{3}\t{4}", i,
          Most(busy[i], times, at - asked), cards[i].Name,
          used, cards[i].Total);
        busy[i] = times;
      }
      asked = at;

      var now = new Dictionary<int, double>();
      foreach (var process in Process.GetProcesses()) using (process) {
        int id = process.Id; if (id == 0) continue;
        double share = 0, before;
        if (!closed.Contains(id)) try {
          now[id] = process.TotalProcessorTime.Ticks;
          if (spent > 0 && last.TryGetValue(id, out before))
            share = Math.Max(0, 100.0 * (now[id] - before) / spent);
        } catch (System.ComponentModel.Win32Exception) {
          closed.Add(id); // a protected program keeps its times to itself
        } catch (InvalidOperationException) { continue; }
        try {
          long size = process.WorkingSet64;
          if (share >= 0.05 || size >= 20000000)
            Print("proc\t{0}\t{1:0.0}\t{2}\t{3}",
              id, share, size, process.ProcessName);
        } catch (InvalidOperationException) { }
      }
      last = now; lastIdle = idle; lastTotal = total;
      output.WriteLine("end"); output.Flush();
      Thread.Sleep(wait);
    }
  }
}
'@
[RexVitals]::Run(SECONDS)
]==]

-- Windows counts every read and write of a program, not only the disk's. It
-- tells only administrators what a program sends, so the network view counts
-- connections.
M.details = HEAD .. GPU .. [==[
  [StructLayout(LayoutKind.Sequential)] struct Counts {
    public ulong a, b, c, Read, Written, d;
  }
  [DllImport("kernel32.dll")] static extern bool GetProcessIoCounters(
    IntPtr process, out Counts counts);
  [DllImport("iphlpapi.dll")] static extern uint GetExtendedTcpTable(
    IntPtr table, ref int size, bool sort, int family, int kind, int zero);

  static string Name(int id) {
    try { using (var p = Process.GetProcessById(id)) return p.ProcessName; }
    catch (ArgumentException) { return null; }
    catch (InvalidOperationException) { return null; }
  }

  static void Disk() {
    foreach (var drive in DriveInfo.GetDrives()) try {
      if (drive.DriveType != DriveType.Fixed || !drive.IsReady) continue;
      Print("vol\t{0}\t{1}\t{2}", drive.Name.TrimEnd('\\'),
        drive.TotalSize - drive.TotalFreeSpace, drive.TotalSize);
    } catch (IOException) { }
    foreach (var p in Process.GetProcesses()) using (p) try {
      Counts counts;
      if (p.Id != 0 && GetProcessIoCounters(p.Handle, out counts))
        Print("use\tdisk\t{0}\t{1}\t{2}\t{3}",
          p.Id, counts.Read, counts.Written, p.ProcessName);
    } catch (System.ComponentModel.Win32Exception) {
    } catch (InvalidOperationException) { }
  }

  // Connected sockets in one table. Rows differ between IPv4 and IPv6.
  static void Count(Dictionary<int, int> found, int family,
      int row, int state, int owner) {
    int size = 0;
    GetExtendedTcpTable(IntPtr.Zero, ref size, false, family, 5, 0);
    size += 4096;
    IntPtr table = Marshal.AllocHGlobal(size);
    try {
      if (GetExtendedTcpTable(table, ref size, false, family, 5, 0) != 0)
        return;
      int rows = Marshal.ReadInt32(table);
      for (int i = 0, at = 4; i < rows; i++, at += row) {
        if (Marshal.ReadInt32(table, at + state) != 5) continue;
        int id = Marshal.ReadInt32(table, at + owner), n;
        found.TryGetValue(id, out n); found[id] = n + 1;
      }
    } finally { Marshal.FreeHGlobal(table); }
  }

  static void Network() {
    var found = new Dictionary<int, int>();
    Count(found, 2, 24, 0, 20); Count(found, 23, 56, 48, 52);
    foreach (var one in found) { string name = Name(one.Key);
      if (name != null)
        Print("use\tconnections\t{0}\t{1}\t\t{2}", one.Key, one.Value, name);
    }
  }

  static List<Card> cards;
  static Dictionary<string, long[]> last = new Dictionary<string, long[]>();
  static double asked;
  static void Gpu() {
    if (cards == null) cards = Cards();
    var now = new Dictionary<string, long[]>(); double at = Now();
    foreach (var p in Process.GetProcesses()) using (p) try {
      if (p.Id == 0) continue;
      IntPtr handle = p.Handle; double use = 0; long size = 0;
      for (int i = 0; i < cards.Count; i++) {
        string key = i + "/" + p.Id; long[] before;
        now[key] = Busy(cards[i], handle);
        last.TryGetValue(key, out before);
        use = Math.Max(use, Most(before, now[key], at - asked));
        foreach (uint s in cards[i].Local) {
          var answer = Ask(4, cards[i].Id, handle, s);
          if (answer != null) size += Long(answer, 0);
        }
      }
      if (use >= 0.05 || size > 0) Print("use\tgpu\t{0}\t{1:0.0}\t{2}\t{3}",
        p.Id, use, size, p.ProcessName);
    } catch (System.ComponentModel.Win32Exception) {
    } catch (InvalidOperationException) { }
    last = now; asked = at;
  }

  public static void Run(string resource, int seconds) {
    for (int wait = 700;; wait = seconds * 1000) {
      if (resource == "disk") Disk();
      else if (resource == "network") Network();
      else Gpu();
      output.WriteLine("end"); output.Flush();
      Thread.Sleep(wait);
    }
  }
}
'@
[RexVitals]::Run('RESOURCE', SECONDS)
]==]

return M
