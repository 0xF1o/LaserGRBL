//Copyright (c) 2016-2021 Diego Settimi - https://github.com/arkypita/

// This program is free software; you can redistribute it and/or modify  it under the terms of the GPLv3 General Public License as published by  the Free Software Foundation; either version 3 of the License, or (at  your option) any later version.
// This program is distributed in the hope that it will be useful, but  WITHOUT ANY WARRANTY; without even the implied warranty of  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GPLv3  General Public License for more details.
// You should have received a copy of the GNU General Public License along with this program; if not, write to the Free Software  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111-1307, USA.

using System;
using System.Drawing;
using System.Windows.Forms;
using LaserGRBL.Icons;

namespace LaserGRBL
{
	/// <summary>
	/// Non invasive notification of an available update: a small toast in the
	/// bottom-right corner of the main window that
	///  * never takes the focus (WS_EX_NOACTIVATE) and does not block anything,
	///  * closes itself after a few seconds, or with the little x,
	///  * is shown again only for a *different* newer version once dismissed,
	///  * links to the release page when clicked - nothing is downloaded.
	/// </summary>
	internal class UpdateToast : Form
	{
		private const int ToastWidth = 336;
		private const int ToastHeight = 92;
		private const int AutoCloseMs = 12000;
		private const string DismissedSetting = "Update.Dismissed Version";

		private static UpdateToast mCurrent;

		private readonly string mUrl;
		private readonly string mVersion;
		private Timer mTimer;

		private UpdateToast(string url, string version)
		{
			mUrl = url;
			mVersion = version;

			FormBorderStyle = FormBorderStyle.None;
			ShowInTaskbar = false;
			StartPosition = FormStartPosition.Manual;
			Size = new Size(ToastWidth, ToastHeight);
			BackColor = ColorScheme.FormBackColor;
			ForeColor = ColorScheme.FormForeColor;

			PictureBox icon = new PictureBox();
			icon.Location = new Point(12, 14);
			icon.Size = new Size(32, 32);
			icon.SizeMode = PictureBoxSizeMode.Zoom;
			Controls.Add(icon);
			try { IconsMgr.PreparePictureBox(icon, "mdi-cloud-download"); }
			catch (Exception) { } //missing icon: the text is enough

			Label title = new Label();
			title.AutoSize = false;
			title.Location = new Point(54, 8);
			title.Size = new Size(ToastWidth - 84, 18);
			title.Font = new Font(Font, FontStyle.Bold);
			title.Text = Strings.ForkUpdateToastTitle;
			title.BackColor = Color.Transparent;
			title.Cursor = Cursors.Hand;
			title.Click += OpenReleasePage;
			Controls.Add(title);

			Label text = new Label();
			text.AutoSize = false;
			text.Location = new Point(54, 28);
			text.Size = new Size(ToastWidth - 68, 18);
			text.Text = String.Format(Strings.ForkUpdateToastText, version);
			text.BackColor = Color.Transparent;
			text.Cursor = Cursors.Hand;
			text.Click += OpenReleasePage;
			Controls.Add(text);

			LinkLabel link = new LinkLabel();
			link.AutoSize = false;
			link.Location = new Point(54, 52);
			link.Size = new Size(ToastWidth - 84, 18);
			link.Text = Strings.ForkUpdateToastLink;
			link.LinkBehavior = LinkBehavior.HoverUnderline;
			link.LinkColor = ColorScheme.FormForeColor;
			link.ActiveLinkColor = ColorScheme.FormForeColor;
			link.BackColor = Color.Transparent;
			link.LinkClicked += OpenReleasePage;
			Controls.Add(link);

			Label close = new Label();
			close.AutoSize = false;
			close.Location = new Point(ToastWidth - 24, 4);
			close.Size = new Size(18, 18);
			close.Text = "x";
			close.TextAlign = ContentAlignment.MiddleCenter;
			close.BackColor = Color.Transparent;
			close.Cursor = Cursors.Hand;
			close.ForeColor = ColorScheme.FormForeColor;
			new ToolTip().SetToolTip(close, Strings.ForkUpdateToastClose);
			close.Click += delegate { Dismiss(); };
			Controls.Add(close);

			mTimer = new Timer();
			mTimer.Interval = AutoCloseMs;
			mTimer.Tick += delegate { Close(); };
			mTimer.Start();
		}

		/// <summary>Show the notification for an update found by a background check.
		/// Nothing is shown for a version the user already dismissed.</summary>
		public static void Notify(Form owner, ForkUpdate.Result result)
		{
			if (owner == null || result == null || !result.HasUpdate || string.IsNullOrEmpty(result.PageUrl))
				return;

			if (Settings.GetObject<string>(DismissedSetting, null) == result.Latest)
				return; //already seen and dismissed: do not nag

			if (mCurrent != null && !mCurrent.IsDisposed)
				mCurrent.Close();

			UpdateToast toast = new UpdateToast(result.PageUrl, result.Latest);
			mCurrent = toast;

			Rectangle area = owner.WindowState == FormWindowState.Normal
				? owner.RectangleToScreen(owner.ClientRectangle)
				: Screen.FromControl(owner).WorkingArea;

			toast.Location = new Point(area.Right - toast.Width - 12, area.Bottom - toast.Height - 12);
			toast.Show(owner);
		}

		private void OpenReleasePage(object sender, EventArgs e)
		{
			Dismiss();
			Tools.Utils.OpenLink(mUrl);
		}

		private void Dismiss()
		{ Close(); }

		protected override void OnFormClosed(FormClosedEventArgs e)
		{
			//shown once per version: closed by itself, by the x or by following the
			//link, a later start stays silent until a *newer* release appears
			Settings.SetObject(DismissedSetting, mVersion);

			if (mCurrent == this)
				mCurrent = null;
			if (mTimer != null)
			{
				mTimer.Stop();
				mTimer.Dispose();
				mTimer = null;
			}
			base.OnFormClosed(e);
		}

		protected override void OnPaint(PaintEventArgs e)
		{
			base.OnPaint(e);
			using (Pen p = new Pen(ColorScheme.ControlsBorder, 1))
				e.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
		}

		//never steal the focus from the job/console: a click on the toast does not
		//interrupt typing, it only opens the release page
		protected override bool ShowWithoutActivation
		{ get { return true; } }

		protected override CreateParams CreateParams
		{
			get
			{
				CreateParams cp = base.CreateParams;
				cp.ExStyle |= 0x08000000; //WS_EX_NOACTIVATE
				return cp;
			}
		}
	}
}
