//
//  ResolveArtifactSourceMessage.swift
//  TophatKit
//
//  Created by Michael Hughes on 2026-12-18.
//  Copyright © 2026 Shopify. All rights reserved.
//

import Foundation

@_spi(TophatKitInternal)
public struct ResolveArtifactSourceMessage: ExtensionXPCMessage {
	public struct Reply: Codable, Sendable {
		public let sourceURL: URL?

		public init(sourceURL: URL?) {
			self.sourceURL = sourceURL
		}
	}

	let providerID: String
	let parameters: [String: String]

	public init(providerID: String, parameters: [String: String]) {
		self.providerID = providerID
		self.parameters = parameters
	}
}
