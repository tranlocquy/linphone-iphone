/*
 * Copyright (c) 2010-2023 Belledonne Communications SARL.
 *
 * This file is part of Linphone
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <http://www.gnu.org/licenses/>.
 */

import Foundation
import SwiftUI

extension Color {
	
	private static var theme: Theme { ColorProvider.shared.theme }
	
	static let transparentColor = Color(hex: "#00000000")
	static let black = Color(hex: "#000000")
	static let white = Color(hex: "#FFFFFF")
	
	static var orangeMain100: Color { theme.main100 }
	static var orangeMain500: Color { theme.main500 }
	
	// AvatarAI midnight/slate neutrals.
	static let grayMain2c800 = Color(hex: "#172133")
	static let grayMain2c800Alpha65 = Color(hex: "#A6172133")
	static let grayMain2c700 = Color(hex: "#2B3A4B")
	static let grayMain2c600 = Color(hex: "#475569")
	static let grayMain2c500 = Color(hex: "#64748B")
	static let grayMain2c400 = Color(hex: "#94A3B8")
	static let grayMain2c300 = Color(hex: "#CBD5E1")
	static let grayMain2c200 = Color(hex: "#E2E8F0")
	static let grayMain2c100 = Color(hex: "#F1F5F9")
	
	static let gray100 = Color(hex: "#F8FAFC")
	static let gray200 = Color(hex: "#E9EEF5")
	static let gray300 = Color(hex: "#C7D0DC")
	static let gray400 = Color(hex: "#8A96A6")
	static let gray500 = Color(hex: "#465365")
	static let gray600 = Color(hex: "#263140")
	static let gray900 = Color(hex: "#0B111B")
	
	static let redDanger200 = Color(hex: "#F5CCBE")
	static let redDanger500 = Color(hex: "#D94B4B")
	static let redDanger700 = Color(hex: "#9E3548")
	
	static let greenSuccess500 = Color(hex: "#238B63")
	static let greenSuccess700 = Color(hex: "#377D71")
	static let greenSuccess200 = Color(hex: "#ACF5C1")
	
	static let blueInfo100 = Color(hex: "#E8F2FF")
	static let blueInfo500 = Color(hex: "#3478C7")
	
	static let orangeWarning600 = Color(hex: "#C28A00")
	
	static let orangeAway = Color(hex: "#E58B2A")
	
	init(hex: String) {
		let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
		var int: UInt64 = 0
		Scanner(string: hex).scanHexInt64(&int)
		let alpha, red, green, blue: UInt64
		switch hex.count {
		case 3: // RGB (12-bit)
			(alpha, red, green, blue) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
		case 6: // RGB (24-bit)
			(alpha, red, green, blue) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
		case 8: // ARGB (32-bit)
			(alpha, red, green, blue) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
		default:
			(alpha, red, green, blue) = (1, 1, 1, 0)
		}
		
		self.init(
			.sRGB,
			red: Double(red) / 255,
			green: Double(green) / 255,
			blue: Double(blue) / 255,
			opacity: Double(alpha) / 255
		)
	}
}
