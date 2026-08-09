/*
 * Copyright (c) 2010-2023 Belledonne Communications SARL.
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
import UniformTypeIdentifiers

struct SettingsFragment: View {
	
	@StateObject private var settingsViewModel = SettingsViewModel()
	@ObservedObject private var themeManager = ThemeManager.shared
	@ObservedObject private var soundPlayer = SoundPlayer.shared
	
	@Binding var isShowSettingsFragment: Bool
	
	@State var securityIsOpen: Bool = false
	@State var callsIsOpen: Bool = false
	@State var conversationsIsOpen: Bool = false
	@State var contactsIsOpen: Bool = false
	@State var meetingsIsOpen: Bool = false
	@State var networkIsOpen: Bool = false
	@State var userInterfaceIsOpen: Bool = false
	
	var body: some View {
		NavigationView {
			ZStack {
				VStack(spacing: 1) {
					Rectangle()
						.foregroundColor(Color.orangeMain500)
						.edgesIgnoringSafeArea(.top)
						.frame(height: 0)
					
					HStack {
						Image("caret-left")
							.renderingMode(.template)
							.resizable()
							.foregroundStyle(Color.orangeMain500)
							.frame(width: 25, height: 25, alignment: .leading)
							.padding(.all, 10)
							.padding(.top, 4)
							.padding(.leading, -10)
							.onTapGesture {
								settingsViewModel.saveChangesWhenLeaving()
								withAnimation {
									if isShowSettingsFragment {
										isShowSettingsFragment = false
									}
								}
							}
						
						Text("settings_title")
							.default_text_style_orange_800(styleSize: 16)
							.frame(maxWidth: .infinity, alignment: .leading)
							.padding(.top, 4)
							.lineLimit(1)
						
						Spacer()
					}
					.frame(maxWidth: .infinity)
					.frame(height: 50)
					.padding(.horizontal)
					.padding(.bottom, 4)
					.background(.white)
					
					ScrollView {
						VStack(spacing: 0) {
							// TODO: Wait for VFS fix
							/*
							HStack(alignment: .center) {
								Text("settings_security_title")
									.default_text_style_800(styleSize: 18)
									.frame(maxWidth: .infinity, alignment: .leading)
								
								Spacer()
								
								Image(securityIsOpen ? "caret-up" : "caret-down")
									.renderingMode(.template)
									.resizable()
									.foregroundStyle(Color.grayMain2c600)
									.frame(width: 25, height: 25, alignment: .leading)
									.padding(.all, 10)
							}
							.padding(.vertical, 10)
							.padding(.horizontal, 20)
							.background(Color.gray100)
							.onTapGesture {
								withAnimation {
									securityIsOpen.toggle()
								}
							}
							
							if securityIsOpen {
								VStack(spacing: 0) {
									VStack(spacing: 30) {
										HStack {
											VStack(alignment: .leading, spacing: 2) {
												Text("settings_security_enable_vfs_title")
													.default_text_style_700(styleSize: 15)
												Text("settings_security_enable_vfs_subtitle")
													.foregroundColor(Color.grayMain2c500)
													.default_text_style(styleSize: 14)
											}
											.layoutPriority(1)
											
											Toggle(isOn: $settingsViewModel.enableVfs) {
												EmptyView()
											}
											.toggleStyle(SwitchToggleStyle())
											.disabled(settingsViewModel.enableVfs)
										}
										
										/*
										Toggle("settings_security_prevent_screenshots_title", isOn: $isOn)
											.default_text_style_700(styleSize: 15)
										*/
									}
									.padding(.vertical, 30)
									.padding(.horizontal, 20)
								}
								.background(.white)
								.cornerRadius(15)
								.padding(.horizontal, 20)
								.zIndex(-1)
								.transition(.move(edge: .top))
							}
							*/
							
							HStack(alignment: .center) {
								Text("settings_calls_title")
									.default_text_style_800(styleSize: 18)
									.frame(maxWidth: .infinity, alignment: .leading)
								
								Spacer()
								
								Image(callsIsOpen ? "caret-up" : "caret-down")
									.renderingMode(.template)
									.resizable()
									.foregroundStyle(Color.grayMain2c600)
									.frame(width: 25, height: 25, alignment: .leading)
									.padding(.all, 10)
							}
							.padding(.vertical, 10)
							.padding(.horizontal, 20)
							.background(Color.gray100)
							.onTapGesture {
								withAnimation {
									callsIsOpen.toggle()
								}
							}
							
							if callsIsOpen {
								VStack(spacing: 0) {
									VStack(spacing: 30) {
										Toggle("settings_calls_adaptive_rate_control_title", isOn: $settingsViewModel.adaptiveRateControl)
											.default_text_style_700(styleSize: 15)
										
										/*
										Toggle("settings_calls_enable_video_title", isOn: $settingsViewModel.enableVideo)
											.default_text_style_700(styleSize: 15)
										
										Toggle("settings_calls_vibrate_while_ringing_title", isOn: $isOn)
											.default_text_style_700(styleSize: 15)
										*/
										
										Toggle("settings_calls_auto_record_title", isOn: $settingsViewModel.autoRecord)
											.default_text_style_700(styleSize: 15)
										
										/*
										Button {
										} label: {
											HStack {
												Text("settings_calls_change_ringtone_title")
													.default_text_style_700(styleSize: 15)
													.frame(maxWidth: .infinity, alignment: .leading)
												
												Image("arrow-square-out")
													.renderingMode(.template)
													.resizable()
													.foregroundStyle(Color.grayMain2c600)
													.frame(width: 25, height: 25, alignment: .leading)
													.padding(.trailing, 10)
											}
										}
										*/
										
										NavigationLink(destination: {
											SettingsAdvancedCallFragment(settingsViewModel: settingsViewModel)
										}, label: {
											HStack(alignment: .center) {
												Text("settings_advanced_calls")
													.default_text_style_700(styleSize: 15)
													.frame(maxWidth: .infinity, alignment: .leading)
												
												Spacer()
												
												Image("caret-right")
													.renderingMode(.template)
													.resizable()
													.foregroundStyle(Color.grayMain2c600)
													.frame(width: 25, height: 25, alignment: .leading)
											}
											.frame(maxWidth: .infinity)
											
										})
									}
									.padding(.vertical, 30)
									.padding(.horizontal, 20)
								}
								.background(.white)
								.cornerRadius(15)
								.padding(.horizontal, 20)
								.zIndex(-2)
								.transition(.move(edge: .top))
								.background(Color.gray100)
							}
							
							HStack(alignment: .center) {
								Text("settings_conversations_title")
									.default_text_style_800(styleSize: 18)
									.frame(maxWidth: .infinity, alignment: .leading)
								
								Spacer()
								
								Image(conversationsIsOpen ? "caret-up" : "caret-down")
									.renderingMode(.template)
									.resizable()
									.foregroundStyle(Color.grayMain2c600)
									.frame(width: 25, height: 25, alignment: .leading)
									.padding(.all, 10)
							}
							.padding(.vertical, 10)
							.padding(.horizontal, 20)
							.background(Color.gray100)
							.onTapGesture {
								withAnimation {
									conversationsIsOpen.toggle()
								}
							}
							
							if conversationsIsOpen {
								VStack(spacing: 0) {
									VStack(spacing: 30) {
										Toggle("settings_conversations_auto_download_title", isOn: $settingsViewModel.autoDownload)
											.default_text_style_700(styleSize: 15)
										
										Toggle("settings_conversations_hide_message_content_in_notif_title", isOn: $settingsViewModel.hideNotificationContent)
											.default_text_style_700(styleSize: 15)

										VStack(alignment: .leading, spacing: 12) {
											HStack {
												VStack(alignment: .leading, spacing: 2) {
													Text("Message and reaction sounds")
														.default_text_style_700(styleSize: 15)
													Text("Controls in-app send, receive, and reaction sounds.")
														.default_text_style(styleSize: 13)
														.foregroundStyle(Color.grayMain2c500)
												}

												Spacer()

												Text("\(Int((soundPlayer.messageSoundVolume * 100).rounded()))%")
													.default_text_style_600(styleSize: 14)
													.foregroundStyle(Color.grayMain2c600)
													.monospacedDigit()
											}

											HStack(spacing: 12) {
												Image(systemName: soundPlayer.messageSoundVolume == 0 ? "speaker.slash.fill" : "speaker.fill")
													.foregroundStyle(Color.grayMain2c500)

												Slider(
													value: Binding(
														get: { soundPlayer.messageSoundVolume },
														set: { soundPlayer.setMessageSoundVolume($0) }
													),
													in: 0...1,
													step: 0.05,
													onEditingChanged: { isEditing in
														if !isEditing {
															soundPlayer.playIncomingMessage()
														}
													}
												)
												.tint(Color.orangeMain500)
												.accessibilityLabel(Text("Message sound volume"))

												Image(systemName: "speaker.wave.3.fill")
													.foregroundStyle(Color.grayMain2c500)
											}

											Button {
												soundPlayer.playIncomingMessage()
											} label: {
												Label("Play sample", systemImage: "play.fill")
													.default_text_style_600(styleSize: 14)
													.foregroundStyle(soundPlayer.messageSoundVolume == 0 ? Color.grayMain2c400 : Color.orangeMain500)
											}
											.buttonStyle(.plain)
											.disabled(soundPlayer.messageSoundVolume == 0)
										}
									}
									.padding(.vertical, 30)
									.padding(.horizontal, 20)
								}
								.background(.white)
								.cornerRadius(15)
								.padding(.horizontal, 20)
								.zIndex(-3)
								.transition(.move(edge: .top))
								.background(Color.gray100)
							}
							
							HStack(alignment: .center) {
								Text("settings_contacts_title")
									.default_text_style_800(styleSize: 18)
									.frame(maxWidth: .infinity, alignment: .leading)
								
								Spacer()
								
								Image(contactsIsOpen ? "caret-up" : "caret-down")
									.renderingMode(.template)
									.resizable()
									.foregroundStyle(Color.grayMain2c600)
									.frame(width: 25, height: 25, alignment: .leading)
									.padding(.all, 10)
							}
							.padding(.vertical, 10)
							.padding(.horizontal, 20)
							.background(Color.gray100)
							.onTapGesture {
								withAnimation {
									contactsIsOpen.toggle()
								}
							}
							
							if contactsIsOpen {
								VStack(spacing: 0) {
									VStack(spacing: 20) {
										NavigationLink(destination: {
											LdapServerConfigurationFragment()
												.environmentObject(settingsViewModel)
										}, label: {
											HStack(alignment: .center) {
												Text("settings_contacts_add_ldap_server_title")
													.default_text_style_700(styleSize: 15)
													.frame(maxWidth: .infinity, alignment: .leading)
												
												Spacer()
												
												Image("caret-right")
													.renderingMode(.template)
													.resizable()
													.foregroundStyle(Color.grayMain2c600)
													.frame(width: 20, height: 20, alignment: .leading)
													.padding(.all, 10)
											}
											.frame(maxWidth: .infinity)
										})
										
										if !settingsViewModel.ldapServers.isEmpty {
											ForEach(settingsViewModel.ldapServers, id: \.self) { ldap in
												NavigationLink(destination: {
													LdapServerConfigurationFragment(url: ldap)
														.environmentObject(settingsViewModel)
												}, label: {
													HStack(alignment: .center) {
														Text(ldap)
															.default_text_style_700(styleSize: 15)
															.frame(maxWidth: .infinity, alignment: .leading)
														
														Spacer()
														
														Image("pencil-simple")
															.renderingMode(.template)
															.resizable()
															.foregroundStyle(Color.grayMain2c600)
															.frame(width: 20, height: 20, alignment: .leading)
															.padding(.all, 10)
													}
													.padding(.horizontal, 10)
													.frame(maxWidth: .infinity)
												})
											}
										}
										
										NavigationLink(destination: {
											CardDavAddressBookConfigurationFragment()
												.environmentObject(settingsViewModel)
										}, label: {
											HStack(alignment: .center) {
												Text("settings_contacts_add_carddav_server_title")
													.default_text_style_700(styleSize: 15)
													.frame(maxWidth: .infinity, alignment: .leading)
												
												Spacer()
												
												Image("caret-right")
													.renderingMode(.template)
													.resizable()
													.foregroundStyle(Color.grayMain2c600)
													.frame(width: 20, height: 20, alignment: .leading)
													.padding(.all, 10)
											}
											.frame(maxWidth: .infinity)
										})
										
										if !settingsViewModel.cardDavFriendsLists.isEmpty {
											ForEach(settingsViewModel.cardDavFriendsLists, id: \.self) { cardDavName in
												NavigationLink(destination: {
													CardDavAddressBookConfigurationFragment(name: cardDavName)
												  .environmentObject(settingsViewModel)
												}, label: {
													HStack(alignment: .center) {
														Text(cardDavName)
															.default_text_style_700(styleSize: 15)
															.frame(maxWidth: .infinity, alignment: .leading)
														
														Spacer()
														
														Image("pencil-simple")
															.renderingMode(.template)
															.resizable()
															.foregroundStyle(Color.grayMain2c600)
															.frame(width: 20, height: 20, alignment: .leading)
															.padding(.all, 10)
													}
													.padding(.horizontal, 10)
													.frame(maxWidth: .infinity)
												})
											}
										}
									}
									.padding(.vertical, 30)
									.padding(.horizontal, 20)
								}
								.background(.white)
								.cornerRadius(15)
								.padding(.horizontal, 20)
								.zIndex(-4)
								.transition(.move(edge: .top))
								.background(Color.gray100)
							}
							
							if SharedMainViewModel.meetingsMenuVisible {
								HStack(alignment: .center) {
									Text("settings_meetings_title")
										.default_text_style_800(styleSize: 18)
										.frame(maxWidth: .infinity, alignment: .leading)

									Spacer()

									Image(meetingsIsOpen ? "caret-up" : "caret-down")
										.renderingMode(.template)
										.resizable()
										.foregroundStyle(Color.grayMain2c600)
										.frame(width: 25, height: 25, alignment: .leading)
										.padding(.all, 10)
								}
								.padding(.vertical, 10)
								.padding(.horizontal, 20)
								.background(Color.gray100)
								.onTapGesture {
									withAnimation {
										meetingsIsOpen.toggle()
									}
								}
							
								if meetingsIsOpen {
									VStack(spacing: 0) {
										VStack(spacing: 30) {
											Toggle("settings_meetings_show_past_meetings_title", isOn: $settingsViewModel.showPastMeetings)
												.default_text_style_700(styleSize: 15)
											
											VStack(alignment: .leading) {
												Text("settings_meetings_default_layout_title")
													.default_text_style_700(styleSize: 15)
													.padding(.bottom, -5)

												Menu {
													Button("settings_meetings_layout_active_speaker_label") { settingsViewModel.defaultLayout = String(localized: "settings_meetings_layout_active_speaker_label") }
													Button("settings_meetings_layout_mosaic_label") { settingsViewModel.defaultLayout = String(localized: "settings_meetings_layout_mosaic_label") }
												} label: {
													Text(settingsViewModel.defaultLayout)
														.default_text_style(styleSize: 15)
														.frame(maxWidth: .infinity, alignment: .leading)
													Image("caret-down")
														.renderingMode(.template)
														.resizable()
														.foregroundStyle(Color.grayMain2c500)
														.frame(width: 20, height: 20)
												}
												.frame(height: 25)
												.padding(.horizontal, 20)
												.padding(.vertical, 15)
												.cornerRadius(60)
												.overlay(
													RoundedRectangle(cornerRadius: 60)
														.inset(by: 0.5)
														.stroke(Color.gray200, lineWidth: 1)
												)
											}
										}
										.padding(.vertical, 30)
										.padding(.horizontal, 20)
									}
									.background(.white)
									.cornerRadius(15)
									.padding(.horizontal, 20)
									.zIndex(-5)
									.transition(.move(edge: .top))
									.background(Color.gray100)
								}
							}
							
							HStack(alignment: .center) {
								Text("settings_network_title")
									.default_text_style_800(styleSize: 18)
									.frame(maxWidth: .infinity, alignment: .leading)
								
								Spacer()
								
								Image(networkIsOpen ? "caret-up" : "caret-down")
									.renderingMode(.template)
									.resizable()
									.foregroundStyle(Color.grayMain2c600)
									.frame(width: 25, height: 25, alignment: .leading)
									.padding(.all, 10)
							}
							.padding(.vertical, 10)
							.padding(.horizontal, 20)
							.background(Color.gray100)
							.onTapGesture {
								withAnimation {
									networkIsOpen.toggle()
								}
							}
							
							if networkIsOpen {
								VStack(spacing: 0) {
									VStack(spacing: 30) {
										Toggle("settings_network_use_wifi_only", isOn: $settingsViewModel.useWifiOnly)
											.default_text_style_700(styleSize: 15)
										
										Toggle("settings_network_allow_ipv6", isOn: $settingsViewModel.allowIpv6)
											.default_text_style_700(styleSize: 15)
									}
									.padding(.vertical, 30)
									.padding(.horizontal, 20)
								}
								.background(.white)
								.cornerRadius(15)
								.padding(.horizontal, 20)
								.zIndex(-6)
								.transition(.move(edge: .top))
								.background(Color.gray100)
							}

							HStack(alignment: .center) {
								Text("Appearance")
									.default_text_style_800(styleSize: 18)
									.frame(maxWidth: .infinity, alignment: .leading)

								Spacer()

								Circle()
									.fill(themeManager.currentTheme.main500)
									.frame(width: 20, height: 20)

								Image(userInterfaceIsOpen ? "caret-up" : "caret-down")
									.renderingMode(.template)
									.resizable()
									.foregroundStyle(Color.grayMain2c600)
									.frame(width: 25, height: 25, alignment: .leading)
									.padding(.all, 10)
							}
							.padding(.vertical, 10)
							.padding(.horizontal, 20)
							.background(Color.gray100)
							.contentShape(Rectangle())
							.onTapGesture {
								withAnimation {
									userInterfaceIsOpen.toggle()
								}
							}

							if userInterfaceIsOpen {
								AppearanceSettingsContent(themeManager: themeManager)
									.transition(.move(edge: .top).combined(with: .opacity))
									.background(Color.gray100)
							}
							
							/*
							// Hide User interface (Dark mode)
							
							HStack(alignment: .center) {
								Text("manage_account_details_title")
									.default_text_style_800(styleSize: 18)
									.frame(maxWidth: .infinity, alignment: .leading)
								
								Spacer()
								
								Image(userInterfaceIsOpen ? "caret-up" : "caret-down")
									.renderingMode(.template)
									.resizable()
									.foregroundStyle(Color.grayMain2c600)
									.frame(width: 25, height: 25, alignment: .leading)
									.padding(.all, 10)
							}
							.padding(.vertical, 10)
							.padding(.horizontal, 20)
							.background(Color.gray100)
							.onTapGesture {
								withAnimation {
									userInterfaceIsOpen.toggle()
								}
							}
							
							if userInterfaceIsOpen {
								VStack(spacing: 0) {
									VStack(spacing: 30) {
										Toggle("account_settings_avpf_title", isOn: $isOn)
											.default_text_style_700(styleSize: 15)
										
										Toggle("account_settings_avpf_title", isOn: $isOn)
											.default_text_style_700(styleSize: 15)
									}
									.padding(.vertical, 30)
									.padding(.horizontal, 20)
								}
								.background(.white)
								.cornerRadius(15)
							 	.padding(.horizontal, 20)
								.zIndex(-7)
								.transition(.move(edge: .top))
							 	.background(Color.gray100)
							}
							*/
							
							NavigationLink(destination: {
								SettingsAdvancedFragment(settingsViewModel: settingsViewModel)
							}, label: {
								HStack(alignment: .center) {
									Text("settings_advanced_title")
										.default_text_style_800(styleSize: 18)
										.frame(maxWidth: .infinity, alignment: .leading)
									
									Spacer()
									
									Image("caret-right")
										.renderingMode(.template)
										.resizable()
										.foregroundStyle(Color.grayMain2c600)
										.frame(width: 25, height: 25, alignment: .leading)
										.padding(.all, 10)
								}
								.frame(maxWidth: .infinity)
								
							})
							.padding(.vertical, 10)
							.padding(.horizontal, 20)
							.background(Color.gray100)
							
							if AppServices.corePreferences.showDeveloperSettings {
								NavigationLink(destination: {
									SettingsDeveloperFragment(settingsViewModel: settingsViewModel)
								}, label: {
									HStack(alignment: .center) {
										Text("settings_developer_title")
											.default_text_style_800(styleSize: 18)
											.frame(maxWidth: .infinity, alignment: .leading)
										
										Spacer()
										
										Image("caret-right")
											.renderingMode(.template)
											.resizable()
											.foregroundStyle(Color.grayMain2c600)
											.frame(width: 25, height: 25, alignment: .leading)
											.padding(.all, 10)
									}
									.frame(maxWidth: .infinity)
									
								})
								.padding(.vertical, 10)
								.padding(.horizontal, 20)
								.background(Color.gray100)
							}
						}
						.frame(maxWidth: SharedMainViewModel.shared.maxWidth)
						.frame(maxWidth: .infinity)
					}
					.background(Color.gray100)
				}
				.background(Color.gray100)
			}
			.navigationTitle("")
			.navigationBarHidden(true)
		}
		.navigationViewStyle(StackNavigationViewStyle())
	}
}

private struct AppearanceSettingsContent: View {
	@ObservedObject var themeManager: ThemeManager
	@ObservedObject private var messageAppearance = MessageAppearanceManager.shared

	private let columns = [
		GridItem(.adaptive(minimum: 104), spacing: 12)
	]

	var body: some View {
		VStack(alignment: .leading, spacing: 18) {
			VStack(alignment: .leading, spacing: 4) {
				Text("Color scheme")
					.default_text_style_700(styleSize: 15)
				Text("Choose the accent color used for buttons, navigation, and highlights.")
					.default_text_style(styleSize: 14)
					.foregroundStyle(Color.grayMain2c500)
			}

			LazyVGrid(columns: columns, spacing: 12) {
				ForEach(themeManager.selectableThemes, id: \.name) { theme in
					let isSelected = themeManager.selectedThemeName == theme.name

					Button {
						themeManager.applyTheme(named: theme.name)
					} label: {
						VStack(spacing: 8) {
							ZStack {
								Circle()
									.fill(theme.main100)
									.frame(width: 46, height: 46)
								Circle()
									.fill(theme.main500)
									.frame(width: 30, height: 30)

								if isSelected {
									Image(systemName: "checkmark")
										.font(.system(size: 13, weight: .bold))
										.foregroundStyle(.white)
								}
							}

							Text(displayName(for: theme.name))
								.default_text_style_600(styleSize: 13)
								.foregroundStyle(Color.grayMain2c800)
								.lineLimit(1)
						}
						.frame(maxWidth: .infinity)
						.padding(.vertical, 12)
						.background(isSelected ? theme.main100 : Color.white)
						.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
						.overlay {
							RoundedRectangle(cornerRadius: 14, style: .continuous)
								.stroke(isSelected ? theme.main500 : Color.grayMain2c200, lineWidth: isSelected ? 2 : 1)
						}
					}
					.buttonStyle(.plain)
					.accessibilityLabel(Text("\(displayName(for: theme.name)) color scheme"))
					.accessibilityAddTraits(isSelected ? .isSelected : [])
				}
			}

			Divider()
				.background(Color.grayMain2c200)

			VStack(alignment: .leading, spacing: 4) {
				Text("Message bubbles")
					.default_text_style_700(styleSize: 15)
				Text("Change sent, received, typing, and reaction bubble colors.")
					.default_text_style(styleSize: 14)
					.foregroundStyle(Color.grayMain2c500)
			}

			LazyVGrid(columns: columns, spacing: 12) {
				ForEach(messageAppearance.palettes, id: \.name) { palette in
					let isSelected = messageAppearance.selectedPaletteName == palette.name

					Button {
						messageAppearance.applyPalette(named: palette.name)
					} label: {
						VStack(spacing: 9) {
							ZStack {
								Capsule()
									.fill(palette.incomingBubble)
									.frame(width: 48, height: 25)
									.offset(x: -13, y: -6)
								Capsule()
									.fill(palette.outgoingBubble)
									.frame(width: 48, height: 25)
									.offset(x: 13, y: 7)

								if isSelected {
									Circle()
										.fill(themeManager.currentTheme.main500)
										.frame(width: 22, height: 22)
										.overlay {
											Image(systemName: "checkmark")
												.font(.system(size: 11, weight: .bold))
												.foregroundStyle(.white)
										}
										.offset(x: 29, y: -13)
								}
							}
							.frame(height: 48)

							Text(palette.name == "AvatarAI" ? "AvatarAI ★" : palette.name)
								.default_text_style_600(styleSize: 13)
								.foregroundStyle(Color.grayMain2c800)
								.lineLimit(1)
						}
						.frame(maxWidth: .infinity)
						.padding(.vertical, 12)
						.background(Color.white)
						.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
						.overlay {
							RoundedRectangle(cornerRadius: 14, style: .continuous)
								.stroke(
									isSelected ? themeManager.currentTheme.main500 : Color.grayMain2c200,
									lineWidth: isSelected ? 2 : 1
								)
						}
					}
					.buttonStyle(.plain)
					.accessibilityLabel(Text("\(palette.name) message bubble colors"))
					.accessibilityAddTraits(isSelected ? .isSelected : [])
				}
			}

			Text("Your selection is saved automatically.")
				.default_text_style(styleSize: 13)
				.foregroundStyle(Color.grayMain2c500)
		}
		.padding(.vertical, 24)
		.padding(.horizontal, 20)
		.background(.white)
		.cornerRadius(15)
		.padding(.horizontal, 20)
	}

	private func displayName(for themeName: String) -> String {
		switch themeName {
		case "orange": return "AvatarAI ★"
		case "blue": return "Ocean"
		case "green": return "Forest"
		case "lavender": return "Lavender"
		case "coral": return "Coral"
		case "plum": return "Plum"
		case "burgundy": return "Burgundy"
		case "titanium": return "Titanium"
		default: return themeName.capitalized
		}
	}
}
