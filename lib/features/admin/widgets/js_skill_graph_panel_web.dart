// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter

import 'dart:convert';
import 'dart:html' as html;
import 'dart:math' as math;
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';

class SkillGraphNode {
  const SkillGraphNode({
    required this.id,
    required this.label,
    required this.type,
    this.weight = 0.5,
  });

  final String id;
  final String label;
  final String type;
  final double weight;

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'type': type,
        'weight': weight,
      };
}

class SkillGraphEdge {
  const SkillGraphEdge({
    required this.from,
    required this.to,
    required this.kind,
    this.weight = 0.5,
  });

  final String from;
  final String to;
  final String kind;
  final double weight;

  Map<String, dynamic> toJson() => {
        'from': from,
        'to': to,
        'kind': kind,
        'weight': weight,
      };
}

class JsSkillGraphPanel extends StatefulWidget {
  const JsSkillGraphPanel({
    super.key,
    required this.graphId,
    required this.title,
    required this.nodes,
    required this.edges,
    this.height = 340,
  });

  final String graphId;
  final String title;
  final List<SkillGraphNode> nodes;
  final List<SkillGraphEdge> edges;
  final double height;

  @override
  State<JsSkillGraphPanel> createState() => _JsSkillGraphPanelState();
}

class _JsSkillGraphPanelState extends State<JsSkillGraphPanel> {
  static final Set<String> _registeredViewTypes = <String>{};

  late String _viewType;

  @override
  void initState() {
    super.initState();
    _viewType = _buildViewType();
    _registerIfNeeded();
  }

  @override
  void didUpdateWidget(covariant JsSkillGraphPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextViewType = _buildViewType();
    if (nextViewType == _viewType) return;
    setState(() {
      _viewType = nextViewType;
      _registerIfNeeded();
    });
  }

  String _buildViewType() {
    final signature = Object.hashAll([
      widget.title,
      ...widget.nodes
          .map((node) => '${node.id}:${node.weight.toStringAsFixed(3)}'),
      ...widget.edges.map((edge) =>
          '${edge.from}:${edge.to}:${edge.kind}:${edge.weight.toStringAsFixed(3)}'),
    ]).abs();
    return 'js-skill-graph-${widget.graphId}-${widget.nodes.length}-${widget.edges.length}-$signature';
  }

  void _registerIfNeeded() {
    if (_registeredViewTypes.contains(_viewType)) return;

    final canvasId = 'skill-graph-${widget.graphId}-${widget.nodes.length}';
    final nodesJson =
        jsonEncode(widget.nodes.map((node) => node.toJson()).toList());
    final edgesJson =
        jsonEncode(widget.edges.map((edge) => edge.toJson()).toList());
    final titleJson = jsonEncode(widget.title);

    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int _) {
      final root = html.DivElement()
        ..style.width = '100%'
        ..style.height = '${widget.height}px'
        ..style.boxSizing = 'border-box'
        ..style.overflow = 'hidden'
        ..style.padding = '8px';

      final canvas = html.CanvasElement()
        ..id = canvasId
        ..style.width = '100%'
        ..style.height = '${math.max(220, widget.height - 16)}px'
        ..style.display = 'block';

      final renderScript = html.ScriptElement()
        ..type = 'text/javascript'
        ..text = '''
(function () {
  if (typeof window.mustStartrackRenderGraph !== 'function') return;
  window.mustStartrackRenderGraph({
    canvasId: '$canvasId',
    title: $titleJson,
    nodes: $nodesJson,
    edges: $edgesJson
  });
})();
''';

      root.children.add(canvas);
      root.children.add(renderScript);
      return root;
    });

    _registeredViewTypes.add(_viewType);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: HtmlElementView(viewType: _viewType),
    );
  }
}
