/// A web address (the hang tag's QR to shop.example.com): a camera in front of a tag sees it and the barcode together.
bool isWebLink(String code) => RegExp(r'^(https?://|www\.)', caseSensitive: false).hasMatch(code.trim());
