part of '../post_detail_screen.dart';

class _MarketImageOverlap extends SingleChildRenderObjectWidget {
  const _MarketImageOverlap({required this.overlap, required super.child});
  final double overlap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMarketImageOverlap(overlap);

  @override
  void updateRenderObject(
      BuildContext context, _RenderMarketImageOverlap renderObject) {
    renderObject.overlap = overlap;
  }
}

class _RenderMarketImageOverlap extends RenderProxyBox {
  _RenderMarketImageOverlap(this._overlap);
  double _overlap;
  set overlap(double value) {
    if (_overlap == value) return;
    _overlap = value;
    markNeedsLayout();
  }

  double _extent(double height) =>
      (height - _overlap).clamp(0, double.infinity);
  Size _size(Size childSize, BoxConstraints constraints) =>
      constraints.constrain(Size(childSize.width, _extent(childSize.height)));

  @override
  void performLayout() {
    child!.layout(constraints, parentUsesSize: true);
    size = _size(child!.size, constraints);
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _size(child!.getDryLayout(constraints), constraints);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _extent(super.computeMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _extent(super.computeMaxIntrinsicHeight(width));
}
