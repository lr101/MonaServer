// ignore_for_file: implementation_imports, like_button does not export its painters
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:like_button/src/painter/bubbles_painter.dart';
import 'package:like_button/src/painter/circle_painter.dart';
import 'package:like_button/src/utils/like_button_model.dart';
import 'package:like_button/src/utils/like_button_typedef.dart';
import 'package:like_button/src/utils/like_button_util.dart';
import 'package:material_ui/material_ui.dart';

class LikeButtonAnimated extends ConsumerStatefulWidget {
  const LikeButtonAnimated({
    super.key,
    required this.isLikedProvider,
    this.size = 30.0,
    this.likeBuilder,
    this.countBuilder,
    double? bubblesSize,
    double? circleSize,
    this.likeCount,
    this.isLiked = false,
    this.mainAxisAlignment = MainAxisAlignment.center,
    this.crossAxisAlignment = CrossAxisAlignment.center,
    this.animationDuration = const Duration(milliseconds: 1000),
    this.likeCountAnimationType = LikeCountAnimationType.part,
    this.likeCountAnimationDuration = const Duration(milliseconds: 500),
    this.likeCountPadding = const EdgeInsets.only(left: 3.0),
    this.bubblesColor = const BubblesColor(
      dotPrimaryColor: Color(0xFFFFC107),
      dotSecondaryColor: Color(0xFFFF9800),
      dotThirdColor: Color(0xFFFF5722),
      dotLastColor: Color(0xFFF44336),
    ),
    this.circleColor = const CircleColor(
      start: Color(0xFFFF5722),
      end: Color(0xFFFFC107),
    ),
    this.onTap,
    this.countPostion = CountPostion.right,
    this.padding,
    this.countDecoration,
    this.postFrameCallback,
    this.animateLikeChanges = true,
  }) : bubblesSize = bubblesSize ?? size * 2.0,
       circleSize = circleSize ?? size * 0.8;

  /// size of like widget
  final double size;

  /// animation duration to change isLiked state
  final Duration animationDuration;

  /// total size of bubbles
  final double bubblesSize;

  /// colors of bubbles
  final BubblesColor bubblesColor;

  /// size of circle
  final double circleSize;

  /// colors of circle
  final CircleColor circleColor;

  /// tap call back of like button
  final LikeButtonTapCallback? onTap;

  /// whether it is liked
  /// it's initial value
  /// you can get current value from onTap/countBuilder
  final bool? isLiked;

  /// like count
  /// if null, will not show
  /// it's initial value
  /// you can get current value from countBuilder
  final int? likeCount;

  /// mainAxisAlignment for like button
  final MainAxisAlignment mainAxisAlignment;

  /// crossAxisAlignment for like button
  final CrossAxisAlignment crossAxisAlignment;

  /// builder to create like widget
  final LikeWidgetBuilder? likeBuilder;

  /// builder to create like count widget
  final LikeCountWidgetBuilder? countBuilder;

  /// animation duration to change like count
  final Duration likeCountAnimationDuration;

  /// animation type to change like count(none,part,all)
  final LikeCountAnimationType likeCountAnimationType;

  /// padding for like count widget
  final EdgeInsetsGeometry? likeCountPadding;

  /// like count widget postion
  /// left of like widget
  /// right of like widget
  /// top of like widget
  /// bottom of like widget
  final CountPostion countPostion;

  /// padding of like button
  final EdgeInsetsGeometry? padding;

  /// return count widget with decoration
  final CountDecoration? countDecoration;

  /// call back of first frame with LikeButtonState
  final Function(LikeButtonAnimatedState state)? postFrameCallback;

  /// Whether changed like state and count should play their transition effects.
  final bool animateLikeChanges;

  final ProviderListenable<bool?> isLikedProvider;

  @override
  ConsumerState<LikeButtonAnimated> createState() => LikeButtonAnimatedState();
}

class LikeButtonAnimatedState extends ConsumerState<LikeButtonAnimated>
    with TickerProviderStateMixin {
  AnimationController? _controller;
  late Animation<double> _outerCircleAnimation;
  late Animation<double> _innerCircleAnimation;
  late Animation<double> _scaleAnimation;
  late Animation<double> _bubblesAnimation;
  late Animation<Offset> _slidePreValueAnimation;
  late Animation<Offset> _slideCurrentValueAnimation;
  AnimationController? _likeCountController;
  late Animation<double> _opacityAnimation;

  AnimationController? get controller => _controller;
  AnimationController? get likeCountController => _likeCountController;

  bool _pending = false;
  bool? _isLiked = false;
  int? _likeCount;
  int? _preLikeCount;

  bool? get isLiked => _isLiked;
  int? get likeCount => _likeCount;
  int? get preLikeCount => _preLikeCount;
  @override
  void initState() {
    super.initState();

    _isLiked = widget.isLiked;

    _likeCount = widget.likeCount == null
        ? null
        : (widget.likeCount! < 0 ? 0 : widget.likeCount!);
    _preLikeCount = _likeCount;

    _controller = AnimationController(
      duration: widget.animationDuration,
      vsync: this,
    );
    _likeCountController = AnimationController(
      duration: widget.likeCountAnimationDuration,
      vsync: this,
    );

    _initAnimations();

    if (widget.postFrameCallback != null) {
      // ignore: unnecessary_cast
      (WidgetsBinding.instance as WidgetsBinding).addPostFrameCallback((
        Duration timeStamp,
      ) {
        widget.postFrameCallback!.call(this);
      });
    }
  }

  @override
  void didUpdateWidget(LikeButtonAnimated oldWidget) {
    final wasLiked = _isLiked;
    _preLikeCount = _likeCount;
    _isLiked = widget.isLiked ?? false;
    _likeCount = widget.likeCount == null
        ? null
        : (widget.likeCount! < 0 ? 0 : widget.likeCount!);
    if (!widget.animateLikeChanges) {
      _preLikeCount = _likeCount;
      _controller!.reset();
      _likeCountController!.reset();
    } else {
      if (wasLiked != _isLiked) {
        if (_isLiked == true) {
          _controller!.forward(from: 0);
        } else {
          _controller!.reset();
        }
      }
      if (_likeCount != _preLikeCount) {
        _likeCountController!.forward(from: 0);
      }
    }

    if (_controller?.duration != widget.animationDuration) {
      _controller?.dispose();
      _controller = AnimationController(
        duration: widget.animationDuration,
        vsync: this,
      );
      _initControlAnimation();
    }

    if (_likeCountController?.duration != widget.likeCountAnimationDuration) {
      _likeCountController?.dispose();
      _likeCountController = AnimationController(
        duration: widget.likeCountAnimationDuration,
        vsync: this,
      );
      _initLikeCountControllerAnimation();
    }

    super.didUpdateWidget(oldWidget);
  }

  @override
  void dispose() {
    _controller!.dispose();
    _likeCountController!.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget likeCountWidget = _getLikeCountWidget();
    if (widget.countDecoration != null) {
      likeCountWidget =
          widget.countDecoration!(likeCountWidget, _likeCount) ??
          likeCountWidget;
    }
    if (widget.likeCountPadding != null) {
      likeCountWidget = Padding(
        padding: widget.likeCountPadding!,
        child: likeCountWidget,
      );
    }

    List<Widget> children = <Widget>[
      AnimatedBuilder(
        animation: _controller!,
        builder: (BuildContext c, Widget? w) {
          final Widget likeWidget =
              widget.likeBuilder?.call(_isLiked ?? true) ??
              defaultWidgetBuilder(_isLiked ?? true, widget.size);
          return Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              Positioned(
                top: (widget.size - widget.bubblesSize) / 2.0,
                left: (widget.size - widget.bubblesSize) / 2.0,
                child: CustomPaint(
                  size: Size(widget.bubblesSize, widget.bubblesSize),
                  painter: BubblesPainter(
                    currentProgress: _bubblesAnimation.value,
                    color1: widget.bubblesColor.dotPrimaryColor,
                    color2: widget.bubblesColor.dotSecondaryColor,
                    color3: widget.bubblesColor.dotThirdColorReal,
                    color4: widget.bubblesColor.dotLastColorReal,
                  ),
                ),
              ),
              Positioned(
                top: (widget.size - widget.circleSize) / 2.0,
                left: (widget.size - widget.circleSize) / 2.0,
                child: CustomPaint(
                  size: Size(widget.circleSize, widget.circleSize),
                  painter: CirclePainter(
                    innerCircleRadiusProgress: _innerCircleAnimation.value,
                    outerCircleRadiusProgress: _outerCircleAnimation.value,
                    circleColor: widget.circleColor,
                  ),
                ),
              ),
              Container(
                width: widget.size,
                height: widget.size,
                alignment: Alignment.center,
                child: Transform.scale(
                  scale: ((_isLiked ?? true) && _controller!.isAnimating)
                      ? _scaleAnimation.value
                      : 1.0,
                  child: SizedBox(
                    height: widget.size,
                    width: widget.size,
                    child: likeWidget,
                  ),
                ),
              ),
            ],
          );
        },
      ),
      likeCountWidget,
    ];

    if (widget.countPostion == CountPostion.left ||
        widget.countPostion == CountPostion.top) {
      children = children.reversed.toList();
    }
    Widget result =
        (widget.countPostion == CountPostion.left ||
            widget.countPostion == CountPostion.right)
        ? Row(
            mainAxisAlignment: widget.mainAxisAlignment,
            crossAxisAlignment: widget.crossAxisAlignment,
            children: children,
          )
        : Column(
            mainAxisAlignment: widget.mainAxisAlignment,
            crossAxisAlignment: widget.crossAxisAlignment,
            children: children,
          );

    if (widget.padding != null) {
      result = Padding(padding: widget.padding!, child: result);
    }

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: widget.onTap == null ? null : onTap,
      child: result,
    );
  }

  Widget _getLikeCountWidget() {
    if (_likeCount == null) {
      return Container();
    }
    final String likeCount = _likeCount.toString();
    final String preLikeCount = _preLikeCount.toString();

    int didIndex = 0;
    if (preLikeCount.length == likeCount.length) {
      for (; didIndex < likeCount.length; didIndex++) {
        if (likeCount[didIndex] != preLikeCount[didIndex]) {
          break;
        }
      }
    }
    final bool allChange =
        preLikeCount.length != likeCount.length || didIndex == 0;

    Widget result;

    if (widget.likeCountAnimationType == LikeCountAnimationType.none ||
        _likeCount == _preLikeCount) {
      result = _createLikeCountWidget(
        _likeCount,
        _isLiked ?? true,
        _likeCount.toString(),
      );
    } else if (widget.likeCountAnimationType == LikeCountAnimationType.part &&
        !allChange) {
      final String samePart = likeCount.substring(0, didIndex);
      final String preText = preLikeCount.substring(
        didIndex,
        preLikeCount.length,
      );
      final String text = likeCount.substring(didIndex, likeCount.length);
      final Widget preSameWidget = _createLikeCountWidget(
        _preLikeCount,
        !(_isLiked ?? true),
        samePart,
      );
      final Widget currentSameWidget = _createLikeCountWidget(
        _likeCount,
        _isLiked ?? true,
        samePart,
      );
      final Widget preWidget = _createLikeCountWidget(
        _preLikeCount,
        !(_isLiked ?? true),
        preText,
      );
      final Widget currentWidget = _createLikeCountWidget(
        _likeCount,
        _isLiked ?? true,
        text,
      );

      result = AnimatedBuilder(
        animation: _likeCountController!,
        builder: (BuildContext b, Widget? w) {
          return Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Stack(
                  fit: StackFit.passthrough,
                  children: <Widget>[
                    Opacity(
                      opacity: _opacityAnimation.value,
                      child: currentSameWidget,
                    ),
                    Opacity(
                      opacity: 1.0 - _opacityAnimation.value,
                      child: preSameWidget,
                    ),
                  ],
                ),
                Stack(
                  fit: StackFit.passthrough,
                  children: <Widget>[
                    FractionalTranslation(
                      translation: _preLikeCount! > _likeCount!
                          ? _slideCurrentValueAnimation.value
                          : -_slideCurrentValueAnimation.value,
                      child: currentWidget,
                    ),
                    FractionalTranslation(
                      translation: _preLikeCount! > _likeCount!
                          ? _slidePreValueAnimation.value
                          : -_slidePreValueAnimation.value,
                      child: preWidget,
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      );
    } else {
      result = AnimatedBuilder(
        animation: _likeCountController!,
        builder: (BuildContext b, Widget? w) {
          return Stack(
            fit: StackFit.passthrough,
            children: <Widget>[
              FractionalTranslation(
                translation: _preLikeCount! > _likeCount!
                    ? _slideCurrentValueAnimation.value
                    : -_slideCurrentValueAnimation.value,
                child: _createLikeCountWidget(
                  _likeCount,
                  _isLiked ?? true,
                  _likeCount.toString(),
                ),
              ),
              FractionalTranslation(
                translation: _preLikeCount! > _likeCount!
                    ? _slidePreValueAnimation.value
                    : -_slidePreValueAnimation.value,
                child: _createLikeCountWidget(
                  _preLikeCount,
                  !(_isLiked ?? true),
                  _preLikeCount.toString(),
                ),
              ),
            ],
          );
        },
      );
    }

    return ClipRect(clipper: LikeCountClip(), child: result);
  }

  Widget _createLikeCountWidget(int? likeCount, bool isLiked, String text) {
    return widget.countBuilder?.call(likeCount, isLiked, text) ??
        Text(
          text,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        );
  }

  Future<void> onTap() async {
    if (_pending || widget.onTap == null) return;
    _pending = true;
    try {
      await widget.onTap!(_isLiked ?? false);
    } finally {
      _pending = false;
    }
  }

  void _initAnimations() {
    _initControlAnimation();
    _initLikeCountControllerAnimation();
  }

  void _initLikeCountControllerAnimation() {
    _slidePreValueAnimation = _likeCountController!.drive(
      Tween<Offset>(begin: Offset.zero, end: const Offset(0.0, 1.0)),
    );
    _slideCurrentValueAnimation = _likeCountController!.drive(
      Tween<Offset>(begin: const Offset(0.0, -1.0), end: Offset.zero),
    );

    _opacityAnimation = _likeCountController!.drive(
      Tween<double>(begin: 0.0, end: 1.0),
    );
  }

  void _initControlAnimation() {
    _outerCircleAnimation = Tween<double>(begin: 0.1, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller!,
        curve: const Interval(0.0, 0.3, curve: Curves.ease),
      ),
    );
    _innerCircleAnimation = Tween<double>(begin: 0.2, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller!,
        curve: const Interval(0.2, 0.5, curve: Curves.ease),
      ),
    );
    final Animation<double> animate = Tween<double>(begin: 0.2, end: 1.0)
        .animate(
          CurvedAnimation(
            parent: _controller!,
            curve: const Interval(0.35, 0.7, curve: OvershootCurve()),
          ),
        );
    _scaleAnimation = animate;
    _bubblesAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller!,
        curve: const Interval(0.1, 1.0, curve: Curves.decelerate),
      ),
    );
  }
}
