import Foundation
import UIKit
import Combine

final class KeyboardResponder: ObservableObject {
	@Published var currentHeight: CGFloat = 0
	@Published var currentFrame: CGRect = .zero

	private var cancellables: Set<AnyCancellable> = []

	init() {
		let willShow = NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)
		let willChangeFrame = NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
		let willHide = NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)

		Publishers.Merge(willShow, willChangeFrame)
			.map { notification -> CGFloat in
				(notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.height ?? 0
			}
			.merge(with: willHide.map { _ in CGFloat(0) })
			.receive(on: RunLoop.main)
			.assign(to: \.currentHeight, on: self)
			.store(in: &cancellables)

		Publishers.Merge(willShow, willChangeFrame)
			.map { notification -> CGRect in
				(notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
			}
			.merge(with: willHide.map { _ in CGRect.zero })
			.receive(on: RunLoop.main)
			.assign(to: \.currentFrame, on: self)
			.store(in: &cancellables)
	}
}
