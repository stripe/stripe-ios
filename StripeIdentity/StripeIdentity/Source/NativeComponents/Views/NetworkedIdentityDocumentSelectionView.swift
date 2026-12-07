//
//  NetworkedIdentityDocumentSelectionView.swift
//  StripeIdentity
//

@_spi(InternalOnlyAPI) import StripeUICore
import UIKit

protocol NetworkedIdentityDocumentSelectionViewDelegate: AnyObject {
    func networkedIdentityDocumentSelectionView(
        _ view: NetworkedIdentityDocumentSelectionView,
        didSelect document: NetworkedIdentityDocument
    )
}

final class NetworkedIdentityDocumentSelectionView: UIView {
    typealias LabelProvider = (NetworkedIdentityDocument) -> String
    typealias AccessibilityLabelProvider = (NetworkedIdentityDocument, Bool) -> String

    private enum Styling {
        static let spacing: CGFloat = 16
    }

    weak var delegate: NetworkedIdentityDocumentSelectionViewDelegate?

    private(set) var documents: [NetworkedIdentityDocument] = []
    private(set) var selectedDocumentID: String?
    private(set) var isLoading = false
    var accessibilityFocusView: UIView {
        isLoading && loadingContainer.isAccessibilityElement ? loadingContainer : bodyLabel
    }

    private let bodyLabel: UILabel = {
        let label = UILabel()
        label.adjustsFontForContentSizeCategory = true
        label.font = NetworkedIdentityUI.bodyFont
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 0
        return label
    }()

    private let listView = ListView()
    private let loadingContainer = UIView()
    private let loadingIndicator = ActivityIndicator(size: .medium)

    private let stackView: UIStackView = {
        let stackView = UIStackView()
        stackView.axis = .vertical
        stackView.alignment = .fill
        stackView.distribution = .fill
        stackView.spacing = Styling.spacing
        return stackView
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)

        listView.tintColor = .label
        loadingContainer.addSubview(loadingIndicator)
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: loadingContainer.centerXAnchor),
            loadingIndicator.topAnchor.constraint(equalTo: loadingContainer.topAnchor),
            loadingIndicator.bottomAnchor.constraint(equalTo: loadingContainer.bottomAnchor),
        ])
        loadingContainer.isHidden = true
        stackView.addArrangedSubview(bodyLabel)
        stackView.addArrangedSubview(loadingContainer)
        stackView.addArrangedSubview(listView)
        addAndPinSubview(stackView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        bodyText: String,
        documents: [NetworkedIdentityDocument],
        selectedDocumentID: String?,
        labelProvider: @escaping LabelProvider,
        accessibilityLabelProvider: @escaping AccessibilityLabelProvider
    ) {
        self.documents = documents
        self.selectedDocumentID = selectedDocumentID
        isLoading = false
        bodyLabel.text = bodyText
        loadingIndicator.stopAnimating()
        loadingContainer.isHidden = true
        loadingContainer.isAccessibilityElement = false
        loadingContainer.accessibilityLabel = nil
        listView.isHidden = false

        listView.configure(
            with: .init(
                items: documents.map { document in
                    let isSelected = document.id == selectedDocumentID
                    let icon = isSelected ? Image.iconCheckmark : Image.iconDocument
                    return .init(
                        text: labelProvider(document),
                        accessibilityLabel: accessibilityLabelProvider(document, isSelected),
                        accessory: .icon(icon.makeImage(template: true)),
                        onTap: { [weak self] in
                            guard let self else {
                                return
                            }
                            self.delegate?.networkedIdentityDocumentSelectionView(
                                self,
                                didSelect: document
                            )
                        },
                        additionalAccessibilityTraits: isSelected ? .selected : []
                    )
                }
            )
        )
        if let selectedDocumentID,
           let selectedIndex = documents.firstIndex(where: { $0.id == selectedDocumentID }) {
            listView.focusAccessibility(onItemIndex: selectedIndex)
        }
    }

    func configureLoading(bodyText: String, accessibilityLabel: String? = nil) {
        documents = []
        selectedDocumentID = nil
        isLoading = true
        bodyLabel.text = bodyText
        listView.isHidden = true
        loadingContainer.isHidden = false
        loadingContainer.isAccessibilityElement = accessibilityLabel != nil
        loadingContainer.accessibilityLabel = accessibilityLabel
        loadingIndicator.startAnimating()
    }
}
