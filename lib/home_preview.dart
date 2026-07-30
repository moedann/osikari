import 'package:flutter/material.dart';
import 'pages/home_page.dart';

void main() {
  runApp(const HomePagePreview());
}

class HomePagePreview extends StatelessWidget {
  const HomePagePreview({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Home Page Preview',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.pink),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}
