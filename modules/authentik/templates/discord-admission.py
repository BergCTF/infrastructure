source = request.context.get("source")
if getattr(source, "slug", None) != "discord" or getattr(source, "provider_type", None) != "discord":
    return False

discord = request.context.get("prompt_data", {}).get("attributes", {}).get("discord", {})
pending_user = request.context.get("pending_user")
if pending_user is not None and not pending_user.is_active:
    return False
if discord.get("eligible") is not True:
    ak_message("Your Discord account does not meet the guild requirements.")
    return False
if discord.get("internal") is True:
    request.context["user_type"] = "internal"
return True
