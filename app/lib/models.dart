/// Données échangées avec le serveur.
class User {
  final String id;
  final String username;
  final String displayName;
  final String bio;
  final String avatarUrl;
  final String publicKey;
  final bool isContact;
  final bool online;
  final int posts;
  final String role;

  User({
    required this.id,
    required this.username,
    required this.displayName,
    this.bio = '',
    this.avatarUrl = '',
    this.publicKey = '',
    this.isContact = false,
    this.online = false,
    this.posts = 0,
    this.role = 'member',
  });

  factory User.fromJson(Map<String, dynamic> j) => User(
        id: j['id'] as String,
        username: j['username'] as String? ?? '',
        displayName: j['displayName'] as String? ?? '',
        bio: j['bio'] as String? ?? '',
        avatarUrl: j['avatarUrl'] as String? ?? '',
        publicKey: j['publicKey'] as String? ?? '',
        isContact: j['isContact'] as bool? ?? false,
        online: j['online'] as bool? ?? false,
        posts: (j['posts'] as num?)?.toInt() ?? 0,
        role: j['role'] as String? ?? 'member',
      );
}

class Chat {
  final String id;
  final String kind; // direct / group
  final String title;
  final String description;
  final String avatarUrl;
  final bool isPublic;
  final String? ownerId;
  final List<User> members;
  final User? otherUser;
  Map<String, dynamic>? lastMessage;
  int unread;

  Chat({
    required this.id,
    required this.kind,
    required this.title,
    this.description = '',
    this.avatarUrl = '',
    this.isPublic = false,
    this.ownerId,
    this.members = const [],
    this.otherUser,
    this.lastMessage,
    this.unread = 0,
  });

  bool get isGroup => kind == 'group';

  /// Chiffré de bout en bout : discussions à deux et groupes privés (un groupe public est ouvert à tous).
  bool get encrypted => !(isGroup && isPublic);

  factory Chat.fromJson(Map<String, dynamic> j) => Chat(
        id: j['id'] as String,
        kind: j['kind'] as String,
        title: j['title'] as String? ?? '',
        description: j['description'] as String? ?? '',
        avatarUrl: j['avatarUrl'] as String? ?? '',
        isPublic: j['isPublic'] as bool? ?? false,
        ownerId: j['ownerId'] as String?,
        members: ((j['members'] as List?) ?? []).map((e) => User.fromJson(e as Map<String, dynamic>)).toList(),
        otherUser: j['otherUser'] == null ? null : User.fromJson(j['otherUser'] as Map<String, dynamic>),
        lastMessage: j['lastMessage'] as Map<String, dynamic>?,
        unread: (j['unread'] as num?)?.toInt() ?? 0,
      );
}

class Message {
  final int id;
  final String chatId;
  final String? senderId;
  final String kind; // text / image / voice / system
  final String body;
  final String mediaUrl;
  final bool e2e;
  final String ephemeral;
  final int ttlSeconds;
  final DateTime? expiresAt;
  final DateTime createdAt;

  /// Contenu déchiffré : texte, clé et type du média chiffré.
  String text = '';
  String? mediaKey;
  bool unreadable = false;

  Message({
    required this.id,
    required this.chatId,
    required this.senderId,
    required this.kind,
    required this.body,
    required this.mediaUrl,
    required this.e2e,
    required this.ephemeral,
    required this.ttlSeconds,
    required this.expiresAt,
    required this.createdAt,
  });

  factory Message.fromJson(Map<String, dynamic> j) => Message(
        id: (j['id'] as num).toInt(),
        chatId: j['chatId'] as String,
        senderId: j['senderId'] as String?,
        kind: j['kind'] as String,
        body: j['body'] as String? ?? '',
        mediaUrl: j['mediaUrl'] as String? ?? '',
        e2e: j['e2e'] as bool? ?? false,
        ephemeral: j['ephemeral'] as String? ?? 'none',
        ttlSeconds: (j['ttlSeconds'] as num?)?.toInt() ?? 0,
        expiresAt: j['expiresAt'] == null ? null : DateTime.parse(j['expiresAt'] as String).toLocal(),
        createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
      );
}

class Post {
  final String id;
  final String text;
  final String mediaUrl;
  final String visibility;
  final DateTime createdAt;
  final User author;

  // J'aime et commentaires : modifiés sur place quand on appuie sur les boutons.
  int likes;
  bool liked;
  int comments;

  Post({
    required this.id,
    required this.text,
    required this.mediaUrl,
    required this.visibility,
    required this.createdAt,
    required this.author,
    this.likes = 0,
    this.liked = false,
    this.comments = 0,
  });

  factory Post.fromJson(Map<String, dynamic> j) => Post(
        id: j['id'] as String,
        text: j['text'] as String? ?? '',
        mediaUrl: j['mediaUrl'] as String? ?? '',
        visibility: j['visibility'] as String? ?? 'public',
        createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
        author: User.fromJson(j['author'] as Map<String, dynamic>),
        likes: (j['likes'] as num?)?.toInt() ?? 0,
        liked: j['liked'] as bool? ?? false,
        comments: (j['comments'] as num?)?.toInt() ?? 0,
      );
}

class Story {
  final String id;
  final String text;
  final String mediaUrl;
  final String visibility;
  final DateTime createdAt;
  bool seen;

  Story({required this.id, required this.text, required this.mediaUrl, required this.visibility, required this.createdAt, required this.seen});

  factory Story.fromJson(Map<String, dynamic> j) => Story(
        id: j['id'] as String,
        text: j['text'] as String? ?? '',
        mediaUrl: j['mediaUrl'] as String? ?? '',
        visibility: j['visibility'] as String? ?? 'public',
        createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
        seen: j['seen'] as bool? ?? false,
      );
}

class StoryGroup {
  final User author;
  final bool mine;
  final List<Story> stories;

  StoryGroup({required this.author, required this.mine, required this.stories});

  bool get allSeen => stories.every((s) => s.seen);

  factory StoryGroup.fromJson(Map<String, dynamic> j) => StoryGroup(
        author: User.fromJson(j['author'] as Map<String, dynamic>),
        mine: j['mine'] as bool? ?? false,
        stories: ((j['stories'] as List?) ?? []).map((e) => Story.fromJson(e as Map<String, dynamic>)).toList(),
      );
}
