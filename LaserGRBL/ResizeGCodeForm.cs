//Copyright (c) 2016-2021 Diego Settimi - https://github.com/arkypita/

// This program is free software; you can redistribute it and/or modify  it under the terms of the GPLv3 General Public License as published by  the Free Software Foundation; either version 3 of the License, or (at  your option) any later version.
// This program is distributed in the hope that it will be useful, but  WITHOUT ANY WARRANTY; without even the implied warranty of  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the  GPLv3 General Public License for more details.
// You should have received a copy of the GNU General Public License  along with this program; if not, write to the Free Software  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307,  USA. using System;

using System;
using System.Drawing;
using System.Globalization;
using System.Windows.Forms;
using LaserGRBL.UserControls;

namespace LaserGRBL
{
	/// <summary>
	/// Resize/translate the currently loaded G-code program (see GrblFile.ApplyTransform).
	/// The program is rescaled uniformly around a chosen anchor point.
	/// </summary>
	public class ResizeGCodeForm : Form
	{
		private enum AnchorMode { BottomLeft, Center, Origin }

		private const string NumberFormat = "0.0##";

		private readonly GrblFile mFile;
		private readonly GCodeTransform mInitialTransform;

		private readonly decimal mSrcMinX, mSrcMinY, mSrcWidth, mSrcHeight;
		private readonly string mUnit;

		private bool mUpdating = false;
		private Timer mDebounce;

		private Label LblWidth, LblHeight, LblScale, LblPercent, LblUnit, LblAnchor;
		private NumericUpDown NudWidth, NudHeight, NudScale, NudOffsetX, NudOffsetY;
		private ComboBox CmbAnchor;
		private GrblGroupBox GrpOffset;
		private Label LblOffsetX, LblOffsetY;
		private Label LblInfo;
		private Button BtnReset, BtnOk, BtnCancel;

		private class AnchorItem
		{
			public AnchorMode Mode;
			public string Text;

			public AnchorItem(AnchorMode mode, string text)
			{ Mode = mode; Text = text; }

			public override string ToString()
			{ return Text; }
		}

		private ResizeGCodeForm(GrblFile file)
		{
			mFile = file;
			mInitialTransform = file.Transform;

			ProgramRange.XYRange src = file.SourceRange;
			mSrcMinX = src.ValidRange ? src.X.Min : 0m;
			mSrcMinY = src.ValidRange ? src.Y.Min : 0m;
			mSrcWidth = src.ValidRange ? src.Width : 0m;
			mSrcHeight = src.ValidRange ? src.Height : 0m;
			mUnit = file.IsInch ? "in" : "mm";

			InitializeComponent();

			BackColor = ColorScheme.FormBackColor;
			ForeColor = ColorScheme.FormForeColor;
			ThemeMgr.SetTheme(this, true);

			mDebounce = new Timer();
			mDebounce.Interval = 150;
			mDebounce.Tick += mDebounce_Tick;

			PopulateFromTransform(file.Transform);
		}

		public static void CreateAndShowDialog(Form parent, GrblFile file)
		{
			if (file == null || !file.CanTransform) return;

			using (ResizeGCodeForm frm = new ResizeGCodeForm(file))
				frm.ShowDialog(parent);
		}

		private void InitializeComponent()
		{
			this.Text = Strings.ResizeGCodeTitle;
			this.FormBorderStyle = FormBorderStyle.FixedDialog;
			this.MaximizeBox = false;
			this.MinimizeBox = false;
			this.ShowInTaskbar = false;
			this.StartPosition = FormStartPosition.CenterParent;
			this.AutoScaleDimensions = new SizeF(6F, 13F);
			this.AutoScaleMode = AutoScaleMode.Font;
			this.ClientSize = new Size(444, 340);
			this.SuspendLayout();

			LblWidth = MakeLabel(Strings.ResizeGCodeWidth, 12, 15);
			NudWidth = MakeNumeric(110, 12, 140, 0.001m, 10000000m, 3, 1m);
			NudWidth.ValueChanged += NudWidth_ValueChanged;

			LblUnit = MakeLabel(mUnit, 258, 15);

			LblHeight = MakeLabel(Strings.ResizeGCodeHeight, 12, 45);
			NudHeight = MakeNumeric(110, 42, 140, 0.001m, 10000000m, 3, 1m);
			NudHeight.ValueChanged += NudHeight_ValueChanged;

			LblScale = MakeLabel(Strings.ResizeGCodeScale, 12, 75);
			NudScale = MakeNumeric(110, 72, 140, 0.01m, 10000000m, 2, 1m);
			NudScale.ValueChanged += NudScale_ValueChanged;
			LblPercent = MakeLabel("%", 258, 75);

			GrpOffset = new GrblGroupBox();
			GrpOffset.Text = Strings.ResizeGCodeOffset;
			GrpOffset.Location = new Point(12, 105);
			GrpOffset.Size = new Size(420, 62);
			GrpOffset.TabStop = false;

			LblOffsetX = MakeLabel(Strings.ResizeGCodeOffsetX, 10, 27);
			NudOffsetX = MakeNumeric(110, 24, 120, -10000000m, 10000000m, 3, 1m);
			NudOffsetX.ValueChanged += NudOffset_ValueChanged;
			GrpOffset.Controls.Add(LblOffsetX);
			GrpOffset.Controls.Add(NudOffsetX);

			// move the X controls to the first group row
			LblOffsetX.Location = new Point(10, 27);
			NudOffsetX.Location = new Point(110, 24);

			LblOffsetY = MakeLabel(Strings.ResizeGCodeOffsetY, 232, 27);
			NudOffsetY = MakeNumeric(300, 24, 110, -10000000m, 10000000m, 3, 1m);
			NudOffsetY.ValueChanged += NudOffset_ValueChanged;
			GrpOffset.Controls.Add(LblOffsetY);
			GrpOffset.Controls.Add(NudOffsetY);

			LblAnchor = MakeLabel(Strings.ResizeGCodeAnchor, 12, 182);
			CmbAnchor = new ComboBox();
			CmbAnchor.DropDownStyle = ComboBoxStyle.DropDownList;
			CmbAnchor.Location = new Point(110, 179);
			CmbAnchor.Size = new Size(220, 21);
			CmbAnchor.BackColor = ColorScheme.FormBackColor;
			CmbAnchor.ForeColor = ColorScheme.FormForeColor;
			CmbAnchor.SelectedIndexChanged += CmbAnchor_SelectedIndexChanged;
			CmbAnchor.Items.Add(new AnchorItem(AnchorMode.BottomLeft, Strings.ResizeGCodeAnchorBottomLeft));
			CmbAnchor.Items.Add(new AnchorItem(AnchorMode.Center, Strings.ResizeGCodeAnchorCenter));
			CmbAnchor.Items.Add(new AnchorItem(AnchorMode.Origin, Strings.ResizeGCodeAnchorOrigin));
			CmbAnchor.SelectedIndex = 0;

			LblInfo = new Label();
			LblInfo.Location = new Point(12, 212);
			LblInfo.Size = new Size(420, 70);
			LblInfo.AutoSize = false;
			LblInfo.Text = "";

			BtnReset = MakeButton(Strings.ResizeGCodeReset, 12);
			BtnReset.Click += BtnReset_Click;

			BtnCancel = MakeButton("Cancel", ClientSize.Width - 12 - 100);
			BtnCancel.DialogResult = DialogResult.None;
			BtnCancel.Click += BtnCancel_Click;

			BtnOk = MakeButton("OK", ClientSize.Width - 12 - 100 - 8 - 100);
			BtnOk.Click += BtnOk_Click;

			this.AcceptButton = BtnOk;
			this.CancelButton = BtnCancel;

			this.Controls.Add(LblWidth);
			this.Controls.Add(NudWidth);
			this.Controls.Add(LblUnit);
			this.Controls.Add(LblHeight);
			this.Controls.Add(NudHeight);
			this.Controls.Add(LblScale);
			this.Controls.Add(NudScale);
			this.Controls.Add(LblPercent);
			this.Controls.Add(GrpOffset);
			this.Controls.Add(LblAnchor);
			this.Controls.Add(CmbAnchor);
			this.Controls.Add(LblInfo);
			this.Controls.Add(BtnReset);
			this.Controls.Add(BtnOk);
			this.Controls.Add(BtnCancel);

			this.ResumeLayout(false);
		}

		private static Label MakeLabel(string text, int x, int y)
		{
			Label lbl = new Label();
			lbl.Text = text;
			lbl.Location = new Point(x, y);
			lbl.AutoSize = true;
			return lbl;
		}

		private static NumericUpDown MakeNumeric(int x, int y, int w, decimal min, decimal max, int decimals, decimal increment)
		{
			NumericUpDown nud = new NumericUpDown();
			nud.Location = new Point(x, y);
			nud.Size = new Size(w, 20);
			nud.Minimum = min;
			nud.Maximum = max;
			nud.DecimalPlaces = decimals;
			nud.Increment = increment;
			nud.BackColor = ColorScheme.FormBackColor;
			nud.ForeColor = ColorScheme.FormForeColor;
			return nud;
		}

		private Button MakeButton(string text, int x)
		{
			Button btn = new Button();
			btn.Text = text;
			btn.Location = new Point(x, ClientSize.Height - 12 - 26);
			btn.Size = new Size(100, 26);
			btn.BackColor = ColorScheme.FormButtonsColor;
			btn.ForeColor = ColorScheme.FormForeColor;
			btn.UseVisualStyleBackColor = false;
			btn.FlatStyle = FlatStyle.Flat;
			btn.FlatAppearance.BorderColor = ColorScheme.ControlsBorder;
			btn.FlatAppearance.BorderSize = 1;
			btn.FlatAppearance.MouseOverBackColor = ColorScheme.ChangeColorBrightness(ColorScheme.FormButtonsColor, -0.15f);
			btn.FlatAppearance.MouseDownBackColor = ColorScheme.ChangeColorBrightness(ColorScheme.FormButtonsColor, -0.25f);
			return btn;
		}

		private void PopulateFromTransform(GCodeTransform transform)
		{
			mUpdating = true;
			try
			{
				decimal scale = transform.Scale;
				NudScale.Value = Clamp(scale * 100m, NudScale);
				NudWidth.Value = Clamp(mSrcWidth * scale, NudWidth);
				NudHeight.Value = Clamp(mSrcHeight * scale, NudHeight);
				NudOffsetX.Value = Clamp(transform.OffsetX, NudOffsetX);
				NudOffsetY.Value = Clamp(transform.OffsetY, NudOffsetY);
				SelectAnchor(transform);
			}
			finally
			{
				mUpdating = false;
			}

			UpdateInfo(BuildTransform());
		}

		private void SelectAnchor(GCodeTransform transform)
		{
			for (int i = 0; i < CmbAnchor.Items.Count; i++)
			{
				AnchorItem item = (AnchorItem)CmbAnchor.Items[i];
				decimal ax, ay;
				AnchorForMode(item.Mode, out ax, out ay);

				if (ax == transform.AnchorX && ay == transform.AnchorY)
				{
					CmbAnchor.SelectedIndex = i;
					return;
				}
			}

			CmbAnchor.SelectedIndex = 0;
		}

		private void AnchorForMode(AnchorMode mode, out decimal ax, out decimal ay)
		{
			switch (mode)
			{
				case AnchorMode.Center:
					ax = mSrcMinX + mSrcWidth / 2m;
					ay = mSrcMinY + mSrcHeight / 2m;
					break;
				case AnchorMode.Origin:
					ax = 0m;
					ay = 0m;
					break;
				default:
					ax = mSrcMinX;
					ay = mSrcMinY;
					break;
			}
		}

		private static decimal Clamp(decimal value, NumericUpDown nud)
		{
			if (value < nud.Minimum) return nud.Minimum;
			if (value > nud.Maximum) return nud.Maximum;
			return value;
		}

		private AnchorMode SelectedAnchor
		{
			get
			{
				AnchorItem item = CmbAnchor.SelectedItem as AnchorItem;
				return item == null ? AnchorMode.BottomLeft : item.Mode;
			}
		}

		private GCodeTransform BuildTransform()
		{
			//derive the scale from the size fields: they are the values the user typed,
			//the percentage field is only a rounded view of them
			decimal scale;
			if (mSrcWidth > 0m)
				scale = NudWidth.Value / mSrcWidth;
			else if (mSrcHeight > 0m)
				scale = NudHeight.Value / mSrcHeight;
			else
				scale = NudScale.Value / 100m;

			if (scale <= 0m)
				scale = 0.001m;

			decimal ax, ay;
			AnchorForMode(SelectedAnchor, out ax, out ay);

			return new GCodeTransform(scale, NudOffsetX.Value, NudOffsetY.Value, ax, ay);
		}

		private void UpdateInfo(GCodeTransform transform)
		{
			decimal minX = transform.TransformX(mSrcMinX);
			decimal maxX = transform.TransformX(mSrcMinX + mSrcWidth);
			decimal minY = transform.TransformY(mSrcMinY);
			decimal maxY = transform.TransformY(mSrcMinY + mSrcHeight);

			string text = string.Format(CultureInfo.CurrentCulture,
				"{0}: {1} x {2} {3}\r\n{4}: {5} x {6} {3}\r\n{7}: {8}, {9}",
				Strings.ResizeGCodeOriginal, mSrcWidth.ToString(NumberFormat, CultureInfo.CurrentCulture), mSrcHeight.ToString(NumberFormat, CultureInfo.CurrentCulture), mUnit,
				Strings.ResizeGCodeResult, (maxX - minX).ToString(NumberFormat, CultureInfo.CurrentCulture), (maxY - minY).ToString(NumberFormat, CultureInfo.CurrentCulture),
				Strings.ResizeGCodePosition, minX.ToString(NumberFormat, CultureInfo.CurrentCulture), minY.ToString(NumberFormat, CultureInfo.CurrentCulture));

			if (mFile.LastSkippedMachineLines > 0)
				text += "\r\n" + string.Format(Strings.ResizeGCodeSkipped, mFile.LastSkippedMachineLines);

			LblInfo.Text = text;
		}

		private void ScheduleApply()
		{
			if (mUpdating || mDebounce == null) return;

			mDebounce.Stop();
			mDebounce.Start();
		}

		private void mDebounce_Tick(object sender, EventArgs e)
		{
			mDebounce.Stop();
			GCodeTransform transform = BuildTransform();
			UpdateInfo(transform);
			mFile.ApplyTransform(transform, true);
		}

		private void NudWidth_ValueChanged(object sender, EventArgs e)
		{
			if (mUpdating) return;

			mUpdating = true;
			try
			{
				if (mSrcWidth > 0m)
					NudScale.Value = Clamp(NudWidth.Value / mSrcWidth * 100m, NudScale);
				if (mSrcWidth > 0m)
					NudHeight.Value = Clamp(NudWidth.Value * mSrcHeight / mSrcWidth, NudHeight);
			}
			finally
			{
				mUpdating = false;
			}

			ScheduleApply();
		}

		private void NudHeight_ValueChanged(object sender, EventArgs e)
		{
			if (mUpdating) return;

			mUpdating = true;
			try
			{
				if (mSrcHeight > 0m)
					NudScale.Value = Clamp(NudHeight.Value / mSrcHeight * 100m, NudScale);
				if (mSrcHeight > 0m)
					NudWidth.Value = Clamp(NudHeight.Value * mSrcWidth / mSrcHeight, NudWidth);
			}
			finally
			{
				mUpdating = false;
			}

			ScheduleApply();
		}

		private void NudScale_ValueChanged(object sender, EventArgs e)
		{
			if (mUpdating) return;

			mUpdating = true;
			try
			{
				decimal scale = NudScale.Value / 100m;
				NudWidth.Value = Clamp(mSrcWidth * scale, NudWidth);
				NudHeight.Value = Clamp(mSrcHeight * scale, NudHeight);
			}
			finally
			{
				mUpdating = false;
			}

			ScheduleApply();
		}

		private void NudOffset_ValueChanged(object sender, EventArgs e)
		{ ScheduleApply(); }

		private void CmbAnchor_SelectedIndexChanged(object sender, EventArgs e)
		{ ScheduleApply(); }

		private void BtnReset_Click(object sender, EventArgs e)
		{
			mDebounce.Stop();
			PopulateFromTransform(GCodeTransform.Identity);
			CmbAnchor.SelectedIndex = 0;

			GCodeTransform transform = BuildTransform();
			UpdateInfo(transform);
			mFile.ApplyTransform(transform, true);
		}

		private void BtnOk_Click(object sender, EventArgs e)
		{
			mDebounce.Stop();
			GCodeTransform transform = BuildTransform();

			//always apply once more with preview=false: even if the same transform was
			//already applied by the debounce, this raises OnFileLoaded and refreshes the
			//main/3D preview (OnFileChanged only refreshes the 2D panel)
			if (mFile.ApplyTransform(transform, false))
			{
				DialogResult = DialogResult.OK;
				Close();
			}
			else
			{
				MessageBox.Show(this, Strings.AlreadyLoading);
			}
		}

		private void BtnCancel_Click(object sender, EventArgs e)
		{
			DialogResult = DialogResult.Cancel;
			Close();
		}

		protected override void OnFormClosing(FormClosingEventArgs e)
		{
			if (mDebounce != null) mDebounce.Stop();

			if (DialogResult != DialogResult.OK && !SameTransform(mFile.Transform, mInitialTransform))
				mFile.ApplyTransform(mInitialTransform, false);

			base.OnFormClosing(e);
		}

		private static bool SameTransform(GCodeTransform a, GCodeTransform b)
		{
			if (a == null || b == null) return a == b;
			return a.Scale == b.Scale && a.OffsetX == b.OffsetX && a.OffsetY == b.OffsetY && a.AnchorX == b.AnchorX && a.AnchorY == b.AnchorY;
		}

		protected override void Dispose(bool disposing)
		{
			if (disposing)
			{
				if (mDebounce != null)
				{
					mDebounce.Stop();
					mDebounce.Dispose();
					mDebounce = null;
				}
			}

			base.Dispose(disposing);
		}
	}
}
