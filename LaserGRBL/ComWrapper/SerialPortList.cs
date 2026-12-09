using System;
using System.Collections.Generic;
using System.IO.Ports;
using System.Linq;

namespace LaserGRBL.ComWrapper
{
	internal static class SerialPortList
	{
		// The Linux launcher sets this to the ports it mapped. Unset means
		// normal Windows enumeration (also used by the launcher's --no-port).
		private static readonly string MappedPorts = Environment.GetEnvironmentVariable("LASERGRBL_COM_PORTS");
		private static readonly HashSet<string> AllowedPorts = string.IsNullOrEmpty(MappedPorts) ? null :
			new HashSet<string>(MappedPorts.Split(';'), StringComparer.OrdinalIgnoreCase);

		internal static string[] GetPortNames()
		{
			return SerialPort.GetPortNames()
				.Where(name => !string.IsNullOrEmpty(name))
				// Some drivers append a non-digit; see LaserGRBL issue #31.
				.Select(name => char.IsDigit(name[name.Length - 1]) ? name : name.Substring(0, name.Length - 1))
				.Where(name => name.Length > 0 && (AllowedPorts == null || AllowedPorts.Contains(name)))
				.Distinct(StringComparer.OrdinalIgnoreCase)
				.ToArray();
		}
	}
}
