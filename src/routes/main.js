import React from "react";
import "./App.css";

function UserProfile() {
  const user = {
    name: "John Doe",
    email: "john.doe@example.com",
    bio: "Software developer passionate about blockchain, contracts, and web apps.",
    avatar:
      "https://via.placeholder.com/150" // Replace with your own image
  };

  return (
    <div className="profile-container">
      <div className="profile-card">
        <img src={user.avatar} alt="User Avatar" className="profile-avatar" />

        <h2 className="profile-name">{user.name}</h2>
        <p className="profile-email">{user.email}</p>

        <p className="profile-bio">{user.bio}</p>

        <button className="profile-btn">Edit Profile</button>
      </div>
    </div>
  );
}

export default UserProfile;
