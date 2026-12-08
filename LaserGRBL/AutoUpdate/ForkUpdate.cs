//Copyright (c) 2016-2021 Diego Settimi - https://github.com/arkypita/

// This program is free software; you can redistribute it and/or modify  it under the terms of the GPLv3 General Public License as published by  the Free Software Foundation; either version 3 of the License, or (at  your option) any later version.
// This program is distributed in the hope that it will be useful, but  WITHOUT ANY WARRANTY; without even the implied warranty of  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GPLv3  General Public License for more details.
// You should have received a copy of the GNU General Public License along with this program; if not, write to the Free Software  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111-1307, USA.

using System;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Text.RegularExpressions;
using System.Threading;

namespace LaserGRBL
{
	/// <summary>
	/// Update check of this fork (0xF1o/LaserGRBL-linux): it only *notifies* when a
	/// newer release exists, it never downloads or installs anything. The user is
	/// sent to the release page and picks the artefact (AppImage or Windows zip).
	///
	/// The upstream updater (see GitHub.cs) cannot be used here: it downloads a
	/// Windows setup, and it compares the assembly version, which is upstream's
	/// and does not change between our builds. Our version is the *package*
	/// version 7.14.1+linux.N (AppImage) / 7.14.1+net48.N (Windows zip), written
	/// next to the exe in VERSION.txt by the build (Linux/Makefile) and by the
	/// zip packaging script.
	/// </summary>
	internal static class ForkUpdate
	{
		public const string Repository = "0xF1o/LaserGRBL-linux";
		public const string ReleasesPage = "https://github.com/" + Repository + "/releases";
		private const string ReleasesApi = "https://api.github.com/repos/" + Repository + "/releases?per_page=30";
		private const string VersionFile = "VERSION.txt";
		private const int Timeout = 10000; //ms

		public class Result
		{
			public bool Manual;
			public string Current;  //7.14.1+linux.30 (null: unknown)
			public string Latest;   //7.14.1+linux.31 (null: nothing newer, see Error)
			public string PageUrl;  //release page of Latest
			public Exception Error;

			public bool HasUpdate
			{ get { return Latest != null; } }
		}

		public delegate void CheckCompletedDlg(Result result);
		/// <summary>Raised on a worker thread: marshal it to the UI thread.</summary>
		public static event CheckCompletedDlg CheckCompleted;

		private static PackageVersion mLocal;
		private static bool mLocalLoaded;

		/// <summary>The installed package version, or null when this is a development
		/// build (no VERSION.txt next to the exe): then there is nothing to compare and
		/// the check is skipped, so a debug build never nags.</summary>
		public static PackageVersion LocalVersion
		{
			get
			{
				if (!mLocalLoaded)
				{
					mLocalLoaded = true;
					try
					{
						string path = System.IO.Path.Combine(AppDomain.CurrentDomain.BaseDirectory, VersionFile);
						if (System.IO.File.Exists(path))
							PackageVersion.TryParseFile(System.IO.File.ReadAllText(path), out mLocal);
					}
					catch (Exception ex) { Logger.LogException("ForkUpdate", ex); }
				}
				return mLocal;
			}
		}

		public static bool IsForkBuild
		{ get { return LocalVersion != null; } }

		/// <summary>Check for a newer release. <paramref name="manual"/> = started from
		/// the menu: report errors and "you are up to date", stay silent otherwise.</summary>
		public static void CheckAsync(bool manual)
		{
			if (!IsForkBuild) return;
			ThreadPool.QueueUserWorkItem(delegate { Check(manual); });
		}

		private static void Check(bool manual)
		{
			Result rv = new Result();
			rv.Manual = manual;
			rv.Current = LocalVersion.Text;

			try
			{
				PackageVersion found = FindNewer(DownloadReleases());
				if (found != null)
				{
					rv.Latest = found.Display;
					rv.PageUrl = found.PageUrl;
					Logger.LogMessage("ForkUpdate", "installed {0}, newest release {1}", rv.Current, found.Display);
				}
			}
			catch (Exception ex)
			{
				Logger.LogException("ForkUpdate", ex);
				rv.Error = ex;
			}

			CheckCompletedDlg handler = CheckCompleted;
			if (handler != null)
				handler(rv);
		}

		private static PackageVersion FindNewer(string json)
		{
			List<Release> releases = Tools.JSONParser.FromJson<List<Release>>(json);
			if (releases == null) return null;

			bool pre = Settings.GetObject("Auto Update Pre", false);

			PackageVersion best = null;
			foreach (Release rel in releases)
			{
				if (rel == null || rel.tag_name == null) continue;
				if (!pre && rel.prerelease) continue;

				PackageVersion v;
				if (!PackageVersion.TryParse(rel.tag_name, out v)) continue;
				if (v.CompareTo(LocalVersion) <= 0) continue;      //not newer than what is running

				v.PageUrl = string.IsNullOrEmpty(rel.html_url) ? ReleasesPage : rel.html_url;
				if (best == null || v.CompareTo(best) > 0)
					best = v;
			}
			return best;
		}

		private static string DownloadReleases()
		{
			HttpWebRequest req = (HttpWebRequest)WebRequest.Create(ReleasesApi);
			req.UserAgent = "LaserGRBL/" + Program.CurrentVersion;  //GitHub rejects requests without one
			req.Accept = "application/vnd.github+json";
			req.Timeout = Timeout;
			req.ReadWriteTimeout = Timeout;
			req.AutomaticDecompression = DecompressionMethods.GZip;

			using (WebResponse resp = req.GetResponse())
			using (StreamReader sr = new StreamReader(resp.GetResponseStream()))
				return sr.ReadToEnd();
		}

		//shape of one entry of the GitHub "list releases" response (nested fields are
		//ignored by the parser, only these are needed)
		private class Release
		{
			public string tag_name;
			public string html_url;
			public bool prerelease;
		}

		/// <summary>
		/// A package version: the upstream version plus our build counter
		/// (7.14.1+linux.30, 7.14.1+net48.30, v7.14.1-linux.30, 7.14.2).
		/// </summary>
		internal class PackageVersion : IComparable<PackageVersion>
		{
			private static readonly Regex Pattern = new Regex(
				@"^\s*v?(?<ver>[0-9]+(?:\.[0-9]+){1,3})(?:[+\-](?:linux|net48)\.(?<build>[0-9]+))?",
				RegexOptions.IgnoreCase);

			//VERSION.txt has a few descriptive lines around the fork build string
			private static readonly Regex Embedded = new Regex(
				@"(?<ver>[0-9]+(?:\.[0-9]+){1,3})[+\-](?:linux|net48)\.(?<build>[0-9]+)",
				RegexOptions.IgnoreCase);

			public static bool TryParseFile(string text, out PackageVersion version)
			{
				version = null;
				if (string.IsNullOrEmpty(text)) return false;

				Match m = Embedded.Match(text);
				if (m.Success)
					return TryBuild(m.Groups["ver"].Value, m.Groups["build"].Value, m.Value, out version);

				foreach (string line in text.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
					if (TryParse(line, out version))
						return true;

				return false;
			}

			public Version Upstream;
			public int Build;
			public string Text;     //as written in VERSION.txt or in the release tag
			public string PageUrl;  //release page (only for the releases read from GitHub)

			public static bool TryParse(string text, out PackageVersion version)
			{
				version = null;
				if (string.IsNullOrEmpty(text)) return false;

				Match m = Pattern.Match(text);
				if (!m.Success) return false;

				return TryBuild(m.Groups["ver"].Value,
					m.Groups["build"].Success ? m.Groups["build"].Value : null, text, out version);
			}

			private static bool TryBuild(string ver, string build, string text, out PackageVersion version)
			{
				version = null;
				while (ver.Split('.').Length < 3) ver += ".0"; //"7.15" -> "7.15.0" for Version

				try
				{
					PackageVersion rv = new PackageVersion();
					rv.Upstream = new Version(ver);
					rv.Build = build == null ? 0 : int.Parse(build);
					rv.Text = text.Trim();
					version = rv;
					return true;
				}
				catch (Exception)
				{
					return false;
				}
			}

			public int CompareTo(PackageVersion other)
			{
				if (other == null) return 1;
				int rv = Upstream.CompareTo(other.Upstream);
				return rv != 0 ? rv : Build.CompareTo(other.Build);
			}

			/// <summary>Text for the user: the release tag without its leading v.</summary>
			public string Display
			{ get { return Text.TrimStart('v', 'V'); } }

			public override string ToString()
			{ return Display; }
		}
	}
}
