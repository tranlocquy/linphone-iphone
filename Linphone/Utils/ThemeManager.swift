/*
 * Copyright (c) 2010-2025 Belledonne Communications SARL.
 *
 * This file is part of linphone-iphone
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

import SwiftUI
import Combine

// MARK: - Theme definition

struct Theme: Equatable {
	let name: String
	let main100: Color
	let main500: Color
}

struct MessagePalette: Equatable {
	let name: String
	let outgoingBubble: Color
	let incomingBubble: Color
	let outgoingReaction: Color
	let incomingReaction: Color
}

// MARK: - Theme Manager

final class ThemeManager: ObservableObject {
	static let shared = ThemeManager()
	private let themeKey = "selectedTheme"
	
	@Published var currentTheme: Theme = ThemeManager.orange
	@Published private(set) var selectedThemeName: String = ThemeManager.orange.name
	
	private init() {
		let storedName = UserDefaults.standard.string(forKey: themeKey)
		let selectedTheme = themes[storedName ?? ""] ?? ThemeManager.orange
		currentTheme = selectedTheme
		selectedThemeName = selectedTheme.name
	}
	
	func applyTheme(named name: String) {
		setTheme(named: name, savePreference: true)
	}

	/// Applies managed/provisioned branding only when the user has not chosen
	/// a color scheme of their own.
	func applyProvisionedTheme(named name: String) {
		guard UserDefaults.standard.string(forKey: themeKey) == nil else { return }
		setTheme(named: name, savePreference: false)
	}

	private func setTheme(named name: String, savePreference: Bool) {
		guard let theme = themes[name] else { return }
		withAnimation(.easeInOut(duration: 0.3)) {
			self.currentTheme = theme
			self.selectedThemeName = theme.name
		}
		if savePreference {
			UserDefaults.standard.setValue(name, forKey: themeKey)
		}
	}
	
	// MARK: - Theme Presets
	
	let themes: [String: Theme] = [
		orange.name: orange,
		yellow.name: yellow,
		green.name: green,
		blue.name: blue,
		red.name: red,
		pink.name: pink,
		purple.name: purple,
		terracotta.name: terracotta,
		lavender.name: lavender,
		honey.name: honey,
		burgundy.name: burgundy,
		mint.name: mint,
		coral.name: coral,
		plum.name: plum,
		titanium.name: titanium,
		mineral_blue.name: mineral_blue
	]

	/// A curated set of palettes that maintain readable contrast throughout
	/// the app. The first entry is the AvatarAI default.
	var selectableThemes: [Theme] {
		[
			Self.orange,
			Self.blue,
			Self.green,
			Self.lavender,
			Self.coral,
			Self.plum,
			Self.burgundy,
			Self.titanium
		]
	}
	
	static let orange = Theme(
		name: "orange",
		// AvatarAI's warm primary color. Keep the preset name as "orange" so
		// existing provisioning and saved preferences automatically use it.
		main100: Color(hex: "#FFF0E5"),
		main500: Color(hex: "#C45112")
	)
	
	static let yellow = Theme(
		name: "yellow",
		main100: Color(hex: "#FFF5D6"),
		main500: Color(hex: "#F5BC00")
	)
	
	static let green = Theme(
		name: "green",
		main100: Color(hex: "#E7F5EE"),
		main500: Color(hex: "#2E6F55")
	)
	
	static let blue = Theme(
		name: "blue",
		main100: Color(hex: "#E8F2FF"),
		main500: Color(hex: "#2563A6")
	)
	
	static let red = Theme(
		name: "red",
		main100: Color(hex: "#FBE1DA"),
		main500: Color(hex: "#E14318")
	)
	
	static let pink = Theme(
		name: "pink",
		main100: Color(hex: "#FFD6F1"),
		main500: Color(hex: "#FF00A9")
	)
	
	static let purple = Theme(
		name: "purple",
		main100: Color(hex: "#FFD6FF"),
		main500: Color(hex: "#800080")
	)
	
	static let terracotta = Theme(
		name: "terracotta",
		main100: Color(hex: "#F2D2C7"),
		main500: Color(hex: "#C86B45")
	)
	
	static let lavender = Theme(
		name: "lavender",
		main100: Color(hex: "#EEECFA"),
		main500: Color(hex: "#6956A8")
	)
	
	static let honey = Theme(
		name: "honey",
		main100: Color(hex: "#FBFCE9"),
		main500: Color(hex: "#D9A441")
	)
	
	static let burgundy = Theme(
		name: "burgundy",
		main100: Color(hex: "#F8E8EC"),
		main500: Color(hex: "#7A1E39")
	)
	
	static let mint = Theme(
		name: "mint",
		main100: Color(hex: "#DEF2E8"),
		main500: Color(hex: "#7AC9A1")
	)
	
	static let coral = Theme(
		name: "coral",
		main100: Color(hex: "#FCE9E7"),
		main500: Color(hex: "#B4473D")
	)
	
	static let plum = Theme(
		name: "plum",
		main100: Color(hex: "#F2E8F1"),
		main500: Color(hex: "#7B4277")
	)
	
	static let titanium = Theme(
		name: "titanium",
		main100: Color(hex: "#EDF0F2"),
		main500: Color(hex: "#5D6872")
	)
	
	static let mineral_blue = Theme(
		name: "mineral_blue",
		main100: Color(hex: "#C5E0F3"),
		main500: Color(hex: "#669ED7")
	)
}

// MARK: - Color Provider (reactive bridge for SwiftUI)

final class ColorProvider: ObservableObject {
	static let shared = ColorProvider()
	
	@Published private(set) var theme: Theme
	private var cancellable: AnyCancellable?
	
	private init() {
		let manager = ThemeManager.shared
		self.theme = manager.currentTheme
		
		cancellable = manager.$currentTheme
			.sink { [weak self] theme in
				withAnimation(.easeInOut(duration: 0.3)) {
					self?.theme = theme
				}
			}
	}
}

// MARK: - Message appearance

final class MessageAppearanceManager: ObservableObject {
	static let shared = MessageAppearanceManager()
	private let paletteKey = "selectedMessagePalette"

	@Published private(set) var currentPalette: MessagePalette
	@Published private(set) var selectedPaletteName: String

	let palettes: [MessagePalette] = [
		MessagePalette(
			name: "AvatarAI",
			outgoingBubble: Color(hex: "#FFF0E5"),
			incomingBubble: Color(hex: "#E8F2FF"),
			outgoingReaction: Color(hex: "#D6E9FF"),
			incomingReaction: Color(hex: "#FFE2CC")
		),
		MessagePalette(
			name: "Ocean",
			outgoingBubble: Color(hex: "#E5F0FF"),
			incomingBubble: Color(hex: "#F1F5F9"),
			outgoingReaction: Color(hex: "#DDE5EE"),
			incomingReaction: Color(hex: "#CFE3FF")
		),
		MessagePalette(
			name: "Sage",
			outgoingBubble: Color(hex: "#E7F5EE"),
			incomingBubble: Color(hex: "#FFF0E5"),
			outgoingReaction: Color(hex: "#FFE2CC"),
			incomingReaction: Color(hex: "#D5EEE2")
		),
		MessagePalette(
			name: "Lavender",
			outgoingBubble: Color(hex: "#F2E8F1"),
			incomingBubble: Color(hex: "#E8F2FF"),
			outgoingReaction: Color(hex: "#D6E9FF"),
			incomingReaction: Color(hex: "#E8D8E6")
		),
		MessagePalette(
			name: "Coral",
			outgoingBubble: Color(hex: "#FCE9E7"),
			incomingBubble: Color(hex: "#EDF0F2"),
			outgoingReaction: Color(hex: "#DCE2E6"),
			incomingReaction: Color(hex: "#F8D8D4")
		),
		MessagePalette(
			name: "Graphite",
			outgoingBubble: Color(hex: "#E7EBEF"),
			incomingBubble: Color(hex: "#F4F0E8"),
			outgoingReaction: Color(hex: "#EAE2D4"),
			incomingReaction: Color(hex: "#D7DEE5")
		)
	]

	private init() {
		let storedName = UserDefaults.standard.string(forKey: paletteKey)
		let defaultPalette = palettes[0]
		let selectedPalette = palettes.first(where: { $0.name == storedName }) ?? defaultPalette
		currentPalette = selectedPalette
		selectedPaletteName = selectedPalette.name
	}

	func applyPalette(named name: String) {
		guard let palette = palettes.first(where: { $0.name == name }) else { return }
		withAnimation(.easeInOut(duration: 0.3)) {
			currentPalette = palette
			selectedPaletteName = palette.name
		}
		UserDefaults.standard.setValue(name, forKey: paletteKey)
	}
}
