//Copyright (c) 2016-2021 Diego Settimi - https://github.com/arkypita/

// This program is free software; you can redistribute it and/or modify  it under the terms of the GPLv3 General Public License as published by  the Free Software Foundation; either version 3 of the License, or (at  your option) any later version.
// This program is distributed in the hope that it will be useful, but  WITHOUT ANY WARRANTY; without even the implied warranty of  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the  GPLv3 General Public License for more details.
// You should have received a copy of the GNU General Public License  along with this program; if not, write to the Free Software  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307,  USA. using System;

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace LaserGRBL
{
	/// <summary>
	/// Uniform scale + translation applied to the XY coordinates of a G-code program.
	///
	/// The transform is always applied to the original program text (see Pass), never to
	/// already transformed / analyzed commands, so it can be recomputed or reset without
	/// accumulating rounding errors.
	///
	/// Only a uniform scale is supported: scaling X and Y by different factors would turn
	/// arcs (G2/G3) into ellipses, which G-code cannot represent.
	/// </summary>
	public class GCodeTransform
	{
		public static readonly GCodeTransform Identity = new GCodeTransform(1m, 0m, 0m, 0m, 0m);

		private static readonly NumberFormatInfo Invariant = CultureInfo.InvariantCulture.NumberFormat;
		private static readonly string NumberFormat = "0.###";

		public decimal Scale { get; private set; }
		public decimal OffsetX { get; private set; }
		public decimal OffsetY { get; private set; }
		public decimal AnchorX { get; private set; }
		public decimal AnchorY { get; private set; }

		public GCodeTransform(decimal scale, decimal offsetX, decimal offsetY, decimal anchorX, decimal anchorY)
		{
			if (scale <= 0m)
				throw new ArgumentOutOfRangeException("scale", "Scale must be greater than zero");

			Scale = scale;
			OffsetX = offsetX;
			OffsetY = offsetY;
			AnchorX = anchorX;
			AnchorY = anchorY;
		}

		public bool IsIdentity
		{ get { return Scale == 1m && OffsetX == 0m && OffsetY == 0m; } }

		public decimal TransformX(decimal x)
		{ return (x - AnchorX) * Scale + AnchorX + OffsetX; }

		public decimal TransformY(decimal y)
		{ return (y - AnchorY) * Scale + AnchorY + OffsetY; }

		public decimal TransformDelta(decimal value)
		{ return value * Scale; }

		public Pass CreatePass()
		{ return new Pass(this); }

		/// <summary>
		/// True if the program selects inches (G20) before millimeters (G21) / never selects mm.
		/// Used only to label the dialog, the scaling math is unit agnostic.
		/// </summary>
		public static bool ProgramUsesInches(IEnumerable<string> sourceLines)
		{
			if (sourceLines == null) return false;

			foreach (string line in sourceLines)
			{
				List<Segment> segments = Tokenize(line);
				if (segments == null) continue;

				foreach (Segment s in segments)
				{
					if (s.Kind != SegmentKind.Word || s.Letter != 'G') continue;
					if (s.Value == 20m) return true;
					if (s.Value == 21m) return false;
				}
			}

			return false;
		}

		/// <summary>
		/// Stateful transformer: one instance must be used to transform a whole program,
		/// because G90/G91 and G90.1/G91.1 are modal.
		/// </summary>
		public sealed class Pass
		{
			private readonly GCodeTransform mTransform;
			private bool mAbsolute = true;      // G90 is the default
			private bool mArcAbsolute = false;  // arc centers (I/J) are relative by default

			internal Pass(GCodeTransform transform)
			{ mTransform = transform; }

			/// <summary>Number of lines left untouched because they use machine coordinates.</summary>
			public int SkippedMachineLines { get; private set; }

			public string Apply(string line)
			{
				if (line == null) return null;
				if (mTransform.IsIdentity) return line;

				List<Segment> segments = Tokenize(line);
				if (segments == null) return line;

				bool machine = false;
				bool hasM = false;
				bool hasMotion = false;

				// Update modal state first: on the same line, G90/G91 applies to the move
				// that follows it, so "G91 X10" is a relative move.
				foreach (Segment s in segments)
				{
					if (s.Kind != SegmentKind.Word) continue;

					if (s.Letter == 'M')
						{ hasM = true; continue; }

					if (s.Letter != 'G') continue;

					decimal g = s.Value;
					if (g == 90m) mAbsolute = true;
					else if (g == 91m) mAbsolute = false;
					else if (g == 90.1m) mArcAbsolute = true;
					else if (g == 91.1m) mArcAbsolute = false;
					else if (g == Math.Truncate(g))
					{
						int gi = (int)g;
						if (gi >= 0 && gi <= 3)
							hasMotion = true;

						// G10/G28/G30/G53 work in machine coordinates or modify the WCS:
						// scaling them would silently corrupt the program, so skip the line.
						if (gi == 10 || gi == 28 || gi == 30 || gi == 53)
							machine = true;
					}
				}

				if (machine)
				{
					SkippedMachineLines++;
					return line;
				}

				// M-codes with coordinates (M92 steps/mm, M206 home offset, ...) are not moves
				if (hasM && !hasMotion)
					return line;

				bool changed = false;
				StringBuilder sb = new StringBuilder(line.Length + 16);

				foreach (Segment s in segments)
				{
					if (s.Kind == SegmentKind.Text)
					{
						sb.Append(s.Text);
						continue;
					}

					decimal value;
					switch (s.Letter)
					{
						case 'X':
							value = mAbsolute ? mTransform.TransformX(s.Value) : mTransform.TransformDelta(s.Value);
							break;
						case 'Y':
							value = mAbsolute ? mTransform.TransformY(s.Value) : mTransform.TransformDelta(s.Value);
							break;
						case 'I':
							// I/J are offsets from the arc start point, unless G90.1 is active
							value = mArcAbsolute ? mTransform.TransformX(s.Value) : mTransform.TransformDelta(s.Value);
							break;
						case 'J':
							value = mArcAbsolute ? mTransform.TransformY(s.Value) : mTransform.TransformDelta(s.Value);
							break;
						case 'R':
							// arc radius: the sign tells whether the arc is > 180 degrees
							value = mTransform.TransformDelta(s.Value);
							break;
						default:
							sb.Append(s.Text);
							continue;
					}

					changed = true;
					sb.Append(s.LetterChar);
					sb.Append(FormatNumber(value));
				}

				return changed ? sb.ToString() : line;
			}
		}

		private static string FormatNumber(decimal value)
		{ return value.ToString(NumberFormat, Invariant); }

		private enum SegmentKind { Text, Word }

		private sealed class Segment
		{
			public SegmentKind Kind;
			public string Text;
			public char LetterChar;
			public char Letter;
			public decimal Value;
		}

		/// <summary>
		/// Split a G-code line into verbatim text and letter/number words, skipping
		/// parenthesized comments and semicolon comments. Returns null on empty input.
		/// </summary>
		private static List<Segment> Tokenize(string line)
		{
			if (string.IsNullOrEmpty(line)) return null;

			List<Segment> segments = new List<Segment>();
			StringBuilder text = new StringBuilder();

			int i = 0;
			while (i < line.Length)
			{
				char c = line[i];

				if (c == ';') // rest of line is a comment
				{
					text.Append(line, i, line.Length - i);
					break;
				}

				if (c == '(') // parenthesized comment, copied verbatim
				{
					int depth = 0;
					int j = i;
					while (j < line.Length)
					{
						if (line[j] == '(') depth++;
						else if (line[j] == ')')
						{
							depth--;
							if (depth == 0) { j++; break; }
						}
						j++;
					}

					text.Append(line, i, j - i);
					i = j;
					continue;
				}

				if (char.IsLetter(c))
				{
					int j = i + 1;
					while (j < line.Length && (line[j] == ' ' || line[j] == '\t')) j++;

					int numberStart = j;
					if (j < line.Length && (line[j] == '-' || line[j] == '+')) j++;
					bool dot = false;
					while (j < line.Length && ((line[j] >= '0' && line[j] <= '9') || (line[j] == '.' && !dot)))
					{
						if (line[j] == '.') dot = true;
						j++;
					}

					decimal value;
					if (j > numberStart && decimal.TryParse(line.Substring(numberStart, j - numberStart), NumberStyles.Float, Invariant, out value))
					{
						if (text.Length > 0)
						{
							segments.Add(new Segment { Kind = SegmentKind.Text, Text = text.ToString() });
							text.Length = 0;
						}

						segments.Add(new Segment
						{
							Kind = SegmentKind.Word,
							Text = line.Substring(i, j - i),
							LetterChar = c,
							Letter = char.ToUpperInvariant(c),
							Value = value
						});

						i = j;
						continue;
					}
				}

				text.Append(c);
				i++;
			}

			if (text.Length > 0)
				segments.Add(new Segment { Kind = SegmentKind.Text, Text = text.ToString() });

			return segments;
		}
	}
}
