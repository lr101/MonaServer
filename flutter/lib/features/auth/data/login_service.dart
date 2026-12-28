import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:string_validator/string_validator.dart';

part 'login_service.g.dart';

class LoginData {
  const LoginData({required this.name, required this.password});

  final String name;
  final String password;
}

class SignupData {
  const SignupData.fromSignupForm({
    this.name,
    this.password,
    this.additionalSignupData,
  });

  final String? name;
  final String? password;
  final Map<String, String>? additionalSignupData;
}

class LoginService {
  Ref ref;

  LoginService({required this.ref});

  Future<String?> authUser(LoginData data) async {
    try {
      return await ref
          .read(authServiceProvider.notifier)
          .login(data.name, data.password);
    } catch (_) {
      return "cannot connect to server";
    }
  }

  Future<String?> signupUser(SignupData data) async {
    try {
      if (data.name == null || data.password == null) {
        return "name or password ar not valid";
      } else if (!emailValidator(data.additionalSignupData!["email"])) {
        return "email does not have the correct format";
      } else {
        return await ref
            .read(authServiceProvider.notifier)
            .signupNewUser(
              data.name!,
              data.password!,
              data.additionalSignupData!["email"]!,
            );
      }
    } catch (_) {
      return "cannot connect to server";
    }
  }

  Future<String?> recoverPassword(String name) {
    try {
      return ref.read(authServiceProvider.notifier).recover(name).then((value) {
        return value ? null : 'User does not have an email address';
      });
    } catch (_) {
      return Future<String>.value("cannot connect to server");
    }
  }

  static String? passwordValidator(String? s) {
    final alphanumeric = RegExp(
      r'^[a-zA-Z0-9!@#$%^&*(),.?":{}|<>~`/\\[\]\-_=+]*$',
    );
    if (s == null) {
      return "input is not valid";
    } else if (s.length < 2) {
      return "at least 2 characters";
    } else if (s.length > 29) {
      return "shorter than 30 characters";
    } else if (!alphanumeric.hasMatch(s)) {
      return "includes not allowed characters";
    }
    return null;
  }

  static String? userValidator(String? s) {
    final alphanumeric = RegExp(r'^[a-zA-Z0-9!#$%^&*]*$');
    if (s == null) {
      return "input is not valid";
    } else if (s.length < 2) {
      return "at least 2 characters";
    } else if (s.length > 29) {
      return "shorter than 30 characters";
    } else if (!alphanumeric.hasMatch(s)) {
      return "includes not allowed characters";
    }
    return null;
  }

  static bool emailValidator(String? s) {
    if (s != null && isEmail(s)) {
      return true;
    } else {
      return false;
    }
  }

  static String? emailValidatorWithErrorMessage(String? s) {
    if (s != null && isEmail(s)) {
      return null;
    } else {
      return "Is not an email";
    }
  }
}

@riverpod
LoginService loginService(Ref ref) => LoginService(ref: ref);
