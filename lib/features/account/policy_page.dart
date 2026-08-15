import 'package:flutter/material.dart';

/// A minimal in-app reader for a single policy entry (社群規範／隱私權政策／
/// 使用者條款／聯絡與申訴方式). The body text is a short placeholder — the
/// client owns the final legal copy per spec — and says so up front.
class PolicyPage extends StatelessWidget {
  const PolicyPage({super.key, required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(body, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}
