import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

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
}

class JsSkillGraphPanel extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return Container(
      height: height,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border:
            Border.all(color: const Color(0xFF1152D4).withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$title (Flutter fallback)',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(
              children: [
                Text(
                  'Vertices: ${nodes.length} | Edges: ${edges.length}',
                  style: GoogleFonts.plusJakartaSans(fontSize: 11),
                ),
                const SizedBox(height: 8),
                ...edges.take(18).map(
                      (edge) => Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Text(
                          '${edge.from} -> ${edge.to} (${edge.kind}, ${edge.weight.toStringAsFixed(2)})',
                          style: GoogleFonts.plusJakartaSans(fontSize: 10),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
