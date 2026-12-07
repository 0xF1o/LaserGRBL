// Development helper to inspect/drive a running LaserGRBL inside Wine.
// See wprobe.csproj for usage. Not shipped in the AppImage.
using System;
using System.Text;
using System.Runtime.InteropServices;

internal static class WProbe
{
	private delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);

	[DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc cb, IntPtr l);
	[DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, EnumProc cb, IntPtr l);
	[DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
	[DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
	[DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr h);
	[DllImport("user32.dll")] private static extern bool IsWindowEnabled(IntPtr h);
	[DllImport("user32.dll")] private static extern bool IsHungAppWindow(IntPtr h);
	[DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr h, out RECT r);
	[DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr h);
	[DllImport("user32.dll")] private static extern IntPtr SendMessageW(IntPtr h, uint msg, IntPtr w, IntPtr l);
	[DllImport("user32.dll")] private static extern bool PostMessageW(IntPtr h, uint msg, IntPtr w, IntPtr l);
	[DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr h, ref POINT p);
	[DllImport("user32.dll")] private static extern bool SetCursorPos(int x, int y);
	[DllImport("user32.dll")] private static extern void mouse_event(uint f, uint dx, uint dy, uint d, IntPtr e);

	[StructLayout(LayoutKind.Sequential)]
	private struct RECT { public int Left, Top, Right, Bottom; }

	[StructLayout(LayoutKind.Sequential)]
	private struct POINT { public int X, Y; }

	private const uint BM_CLICK = 0x00F5;

	private static string Text(IntPtr h)
	{
		var sb = new StringBuilder(512);
		GetWindowTextW(h, sb, sb.Capacity);
		return sb.ToString();
	}

	private static string Cls(IntPtr h)
	{
		var sb = new StringBuilder(256);
		GetClassNameW(h, sb, sb.Capacity);
		return sb.ToString();
	}

	private static int Main(string[] args)
	{
		if (args.Length == 0) { Console.Error.WriteLine("usage: wprobe list|children|click|clickat|hung ..."); return 2; }

		switch (args[0].ToLowerInvariant())
		{
			case "list":
				EnumWindows((h, l) =>
				{
					if (!IsWindowVisible(h)) return true;
					GetWindowRect(h, out RECT r);
					string t = Text(h), c = Cls(h);
					if (t.Length == 0 && c.IndexOf("laser", StringComparison.OrdinalIgnoreCase) < 0) return true;
					Console.WriteLine($"hwnd=0x{h.ToInt64():x} rect={r.Left},{r.Top} {r.Right - r.Left}x{r.Bottom - r.Top} enabled={IsWindowEnabled(h)} hung={IsHungAppWindow(h)} class='{c}' title='{t}'");
					return true;
				}, IntPtr.Zero);
				return 0;

			case "hung":
			{
				bool any = false;
				EnumWindows((h, l) =>
				{
					if (!IsWindowVisible(h) || Text(h).IndexOf(args[1], StringComparison.OrdinalIgnoreCase) < 0) return true;
					any = true;
					Console.WriteLine($"hung={IsHungAppWindow(h)} title='{Text(h)}'");
					return true;
				}, IntPtr.Zero);
				if (!any) Console.WriteLine("no matching window");
				return 0;
			}

			case "children":
			{
				IntPtr top = FindTop(args[1]);
				if (top == IntPtr.Zero) { Console.Error.WriteLine("window not found: " + args[1]); return 1; }
				EnumChildWindows(top, (h, l) =>
				{
					GetWindowRect(h, out RECT r);
					string t = Text(h);
					Console.WriteLine($"hwnd=0x{h.ToInt64():x} class='{Cls(h)}' visible={IsWindowVisible(h)} enabled={IsWindowEnabled(h)} rect={r.Left},{r.Top} {r.Right - r.Left}x{r.Bottom - r.Top} text='{t}'");
					return true;
				}, IntPtr.Zero);
				return 0;
			}

			case "click":
			{
				IntPtr top = FindTop(args[1]);
				if (top == IntPtr.Zero) { Console.Error.WriteLine("window not found: " + args[1]); return 1; }
				string needle = args.Length > 2 ? args[2] : "";
				// prefer an exact (case-insensitive) text match, then a substring
				IntPtr target = IntPtr.Zero;
				EnumChildWindows(top, (h, l) =>
				{
					if (target != IntPtr.Zero) return true;
					if (string.Equals(Text(h), needle, StringComparison.OrdinalIgnoreCase)) target = h;
					return true;
				}, IntPtr.Zero);
				if (target == IntPtr.Zero)
				{
					EnumChildWindows(top, (h, l) =>
					{
						if (target != IntPtr.Zero) return true;
						if (Text(h).IndexOf(needle, StringComparison.OrdinalIgnoreCase) >= 0) target = h;
						return true;
					}, IntPtr.Zero);
				}
				if (target == IntPtr.Zero) { Console.Error.WriteLine($"no control containing '{needle}'"); return 1; }
				SetForegroundWindow(top);
				SendMessageW(target, BM_CLICK, IntPtr.Zero, IntPtr.Zero);
				Console.WriteLine($"clicked 0x{target.ToInt64():x} '{Text(target)}'");
				return 0;
			}

			case "clickat":
			{
				IntPtr h = new IntPtr(Convert.ToInt64(args[1], 16));
				var p = new POINT { X = int.Parse(args[2]), Y = int.Parse(args[3]) };
				SetForegroundWindow(h);
				ClientToScreen(h, ref p);
				SetCursorPos(p.X, p.Y);
				System.Threading.Thread.Sleep(200);
				mouse_event(0x0002, 0, 0, 0, IntPtr.Zero);
				System.Threading.Thread.Sleep(80);
				mouse_event(0x0004, 0, 0, 0, IntPtr.Zero);
				Console.WriteLine($"clicked at screen {p.X},{p.Y}");
				return 0;
			}

			case "close":
			{
				IntPtr top = FindTop(args[1]);
				if (top == IntPtr.Zero) { Console.Error.WriteLine("window not found: " + args[1]); return 1; }
				bool ok = PostMessageW(top, 0x0010 /*WM_CLOSE*/, IntPtr.Zero, IntPtr.Zero);
				Console.WriteLine("WM_CLOSE posted=" + ok);
				return 0;
			}
		}

		Console.Error.WriteLine("unknown command: " + args[0]);
		return 2;
	}

	private static IntPtr FindTop(string title)
	{
		IntPtr found = IntPtr.Zero;
		EnumWindows((h, l) =>
		{
			if (found != IntPtr.Zero || !IsWindowVisible(h)) return true;
			if (Text(h).IndexOf(title, StringComparison.OrdinalIgnoreCase) >= 0) found = h;
			return true;
		}, IntPtr.Zero);
		return found;
	}
}
