import 'package:flutter/material.dart';
import 'edge_preferences.dart';

typedef QuickActionLauncher =
    Future<void> Function({required bool replaceCurrent});

class QuickActionsEdgePanel extends StatefulWidget {
  const QuickActionsEdgePanel({
    super.key,
    required this.child,
    required this.onAddCheque,
    required this.onAddCashPayment,
    this.onAddPriceIncrease,
    this.onAddSalesInvoice,
    this.preferences=const EdgePreferences(),
    this.extraActions=const {},
    this.onSettings,
    this.onPositionChanged,
  });

  final Widget child;
  final QuickActionLauncher onAddCheque;
  final QuickActionLauncher onAddCashPayment;
  final QuickActionLauncher? onAddPriceIncrease;
  final QuickActionLauncher? onAddSalesInvoice;
  final EdgePreferences preferences;
  final Map<String,QuickActionLauncher> extraActions;
  final VoidCallback? onSettings;
  final ValueChanged<double>? onPositionChanged;

  @override
  State<QuickActionsEdgePanel> createState() => _QuickActionsEdgePanelState();
}

class _QuickActionsEdgePanelState extends State<QuickActionsEdgePanel> {
  final GlobalKey _expandedPanelKey = GlobalKey();

  bool _isOpen = false;

  // Tracks only routes launched by this Edge Panel.
  // If another quick action is selected while one of these routes is still
  // active, the new form replaces the old quick-action form instead of
  // stacking underneath it.
  bool _quickActionRouteActive = false;
  int _quickActionGeneration = 0;

  // -1 = top, 0 = center, 1 = bottom.
  double _handleAlignmentY = 0;
  double _dragStartAlignmentY = 0;
  @override
  void initState(){super.initState();_handleAlignmentY=widget.preferences.position;}
  @override
  void didUpdateWidget(covariant QuickActionsEdgePanel oldWidget){super.didUpdateWidget(oldWidget);if(oldWidget.preferences.position!=widget.preferences.position)_handleAlignmentY=widget.preferences.position;if(!widget.preferences.enabled)_isOpen=false;}
  Map<String,QuickActionLauncher> get _actions=>{'cheque':widget.onAddCheque,'cash':widget.onAddCashPayment,if(widget.onAddPriceIncrease!=null)'price_create':widget.onAddPriceIncrease!,if(widget.onAddSalesInvoice!=null)'sales':widget.onAddSalesInvoice!,...widget.extraActions};

  void _toggle() {
    setState(() {
      _isOpen = !_isOpen;
    });
  }

  void _close() {
    if (!_isOpen) {
      return;
    }

    setState(() {
      _isOpen = false;
    });
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (!_isOpen) {
      return;
    }

    final panelContext = _expandedPanelKey.currentContext;
    final renderObject = panelContext?.findRenderObject();

    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return;
    }

    final panelRect =
        renderObject.localToGlobal(Offset.zero) & renderObject.size;

    if (!panelRect.contains(event.position)) {
      // Listener does not consume the pointer event. The underlying page/menu
      // still receives the same tap while the panel closes automatically.
      _close();
    }
  }

  void _startHandleDrag(LongPressStartDetails details) {
    _dragStartAlignmentY = _handleAlignmentY;
  }

  void _updateHandleDrag(
    LongPressMoveUpdateDetails details,
    double availableHeight,
  ) {
    if (availableHeight <= 0) {
      return;
    }

    final alignmentDelta = (details.offsetFromOrigin.dy * 2) / availableHeight;

    final next = (_dragStartAlignmentY + alignmentDelta)
        .clamp(-1.0, 1.0)
        .toDouble();

    if (next == _handleAlignmentY) {
      return;
    }

    setState(() {
      _handleAlignmentY = next;
    });
  }

  Future<void> _run(QuickActionLauncher action) async {
    _close();

    final replaceCurrent = _quickActionRouteActive;

    _quickActionRouteActive = true;
    final generation = ++_quickActionGeneration;

    try {
      await action(replaceCurrent: replaceCurrent);
    } finally {
      // When route A is replaced by route B, A completes first. The generation
      // check prevents A from incorrectly marking B as inactive.
      if (mounted && generation == _quickActionGeneration) {
        _quickActionRouteActive = false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs=widget.preferences;
    final actions=_actions;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if(prefs.enabled) SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return Align(
                  alignment: Alignment(prefs.left?-1:1, _handleAlignmentY),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
                      final offset = Tween<Offset>(
                        begin: Offset(prefs.left?-.35:.35, 0),
                        end: Offset.zero,
                      ).animate(animation);

                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(position: offset, child: child),
                      );
                    },
                    child: _isOpen
                        ? _ExpandedPanel(
                            key: _expandedPanelKey,
                            onClose: _close,
                            preferences:prefs,
                            actions: [for(final id in prefs.items) if(actions.containsKey(id)&&edgeCatalog.containsKey(id)) (id:id,callback:()=>_run(actions[id]!))],
                            onSettings:widget.onSettings==null?null:(){_close();widget.onSettings!();},
                            maxHeight:constraints.maxHeight,
                          )
                        : _CollapsedHandle(
                            key: const ValueKey('quick-actions-collapsed'),
                            onTap: _toggle,
                            preferences:prefs,
                            onSwipe:_toggle,
                            onDragEnd:()=>widget.onPositionChanged?.call(_handleAlignmentY),
                            onLongPressStart: _startHandleDrag,
                            onLongPressMoveUpdate: (details) {
                              _updateHandleDrag(details, constraints.maxHeight);
                            },
                          ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CollapsedHandle extends StatelessWidget {
  const _CollapsedHandle({
    super.key,
    required this.onTap,
    required this.onLongPressStart,
    required this.onLongPressMoveUpdate,
    required this.preferences,
    required this.onSwipe,
    required this.onDragEnd,
  });

  final VoidCallback onTap;
  final GestureLongPressStartCallback onLongPressStart;
  final GestureLongPressMoveUpdateCallback onLongPressMoveUpdate;
  final EdgePreferences preferences;
  final VoidCallback onSwipe,onDragEnd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Semantics(
      button: true,
      label: 'باز کردن میانبرها',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPressStart: onLongPressStart,
        onLongPressMoveUpdate: onLongPressMoveUpdate,
        onLongPressEnd:(_)=>onDragEnd(),
        onHorizontalDragEnd:(d){final v=d.primaryVelocity??0;if(preferences.left?v>50:v< -50)onSwipe();},
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: const BorderRadius.horizontal(
              left: Radius.circular(24),
            ),
            child: Container(
              width: 22,
              height: preferences.size,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: preferences.opacity),
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(24),
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x26000000),
                    blurRadius: 8,
                    offset: Offset(-2, 2),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Icon(
                preferences.left?Icons.chevron_right_rounded:Icons.chevron_left_rounded,
                size: 18,
                color: scheme.onPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ExpandedPanel extends StatelessWidget {
 const _ExpandedPanel({super.key,required this.onClose,required this.preferences,required this.actions,required this.maxHeight,this.onSettings});
 final VoidCallback onClose;
 final VoidCallback? onSettings;
 final EdgePreferences preferences;
 final List<({String id,VoidCallback callback})> actions;
 final double maxHeight;
 @override
 Widget build(BuildContext context){
  final scheme=Theme.of(context).colorScheme;
  return Material(elevation:12,color:scheme.surface,borderRadius:BorderRadius.horizontal(left:Radius.circular(preferences.left?0:24),right:Radius.circular(preferences.left?24:0)),clipBehavior:Clip.antiAlias,
   child:ConstrainedBox(constraints:BoxConstraints(maxHeight:maxHeight,maxWidth:preferences.compact?100:230),child:Padding(padding:const EdgeInsets.all(10),child:Directionality(textDirection:TextDirection.rtl,child:Column(mainAxisSize:MainAxisSize.min,children:[
    if(!preferences.compact)Row(children:[const Expanded(child:Text('میانبرها',style:TextStyle(fontWeight:FontWeight.w800))),if(onSettings!=null)IconButton(tooltip:'تنظیمات پنل',onPressed:onSettings,icon:const Icon(Icons.tune)),IconButton(tooltip:'بستن',onPressed:onClose,icon:const Icon(Icons.close))])
    else Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[if(onSettings!=null)IconButton(visualDensity:VisualDensity.compact,tooltip:'تنظیمات پنل',onPressed:onSettings,icon:const Icon(Icons.tune,size:18)),IconButton(visualDensity:VisualDensity.compact,tooltip:'بستن',onPressed:onClose,icon:const Icon(Icons.close,size:18))]),
    const Divider(height:8),
    Flexible(child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
     if(actions.isEmpty)const Text('میانبری انتخاب نشده است.'),
     for(final a in actions)Padding(padding:const EdgeInsets.only(bottom:6),child:preferences.compact?Tooltip(message:edgeCatalog[a.id]!.label,child:IconButton.filledTonal(onPressed:a.callback,icon:Icon(edgeCatalog[a.id]!.icon),tooltip:edgeCatalog[a.id]!.label)): _QuickActionTile(icon:edgeCatalog[a.id]!.icon,label:edgeCatalog[a.id]!.label,onTap:a.callback)),
    ]))),
   ])))));
 }
}

class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: scheme.primaryContainer.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              Icon(icon, color: scheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              const Icon(Icons.chevron_left_rounded, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}
