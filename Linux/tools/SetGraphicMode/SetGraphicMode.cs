// Writes LaserGRBL's "Graphic Mode" setting (0=AUTO, 1=GDI, 2=DIB, 3=FBO)
// into the Wine prefix without needing the GUI.
using System;
using System.Threading;
using LaserGRBL;

internal static class SetGraphicMode
{
	private static int Main(string[] args)
	{
		if (args.Length != 1 || !int.TryParse(args[0], out int mode) || mode < 0 || mode > 3)
		{
			Console.Error.WriteLine("usage: SetGraphicMode <0=auto|1=gdi|2=dib|3=fbo>");
			return 2;
		}

		Settings.ConfiguredGraphicMode = (Settings.GraphicMode)mode;
		Settings.SetObject("ConfiguredGraphicMode", mode, true);
		// Settings saves on a 2 s debounce timer
		Thread.Sleep(4000);
		Console.WriteLine("ConfiguredGraphicMode=" + Settings.ConfiguredGraphicMode + " (" + mode + ")");
		return 0;
	}
}
