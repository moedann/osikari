# フォントファイルの配置

このフォルダにカスタムフォントのファイルを配置してください。

例:
- assets/fonts/MyFont-Regular.ttf
- assets/fonts/MyFont-Bold.ttf

配置後、`pubspec.yaml` の `flutter:` セクションに次のように追加します:

```yaml
flutter:
  uses-material-design: true

  fonts:
    - family: MyFont
      fonts:
        - asset: assets/fonts/MyFont-Regular.ttf
        - asset: assets/fonts/MyFont-Bold.ttf
          weight: 700
```

`family` 名は `TextStyle(fontFamily: 'MyFont')` や `ThemeData(fontFamily: 'MyFont')` で指定する名前です。
